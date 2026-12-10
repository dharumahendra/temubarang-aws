'use strict';

const crypto = require('node:crypto');
const path = require('node:path');
const express = require('express');
const helmet = require('helmet');
const { rateLimit } = require('express-rate-limit');
const multer = require('multer');
const { validateItem, parseId, parseListQuery, sniffImage } = require('./validation');

// Kode error yang berarti database tidak terjangkau -> balas 503 (bukan 500)
const DB_DOWN_CODES = new Set([
  'ECONNREFUSED', 'ECONNRESET', 'ETIMEDOUT', 'EHOSTUNREACH', 'ENOTFOUND', 'EAI_AGAIN', 'EPIPE',
  'PROTOCOL_CONNECTION_LOST', 'PROTOCOL_SEQUENCE_TIMEOUT', 'POOL_CLOSED', 'ER_CON_COUNT_ERROR',
  'ER_SERVER_SHUTDOWN', 'ER_ACCESS_DENIED_ERROR', 'ER_OPTION_PREVENTS_STATEMENT', 'DB_NOT_READY',
]);

class HttpError extends Error {
  constructor(status, message, details) {
    super(message);
    this.status = status;
    this.details = details;
  }
}

const ah = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

function sha256(s) {
  return crypto.createHash('sha256').update(String(s)).digest();
}

function publicItem(item) {
  const { photoKey, ...rest } = item;
  return { ...rest, hasPhoto: Boolean(photoKey), photoUrl: photoKey ? `/api/items/${item.id}/photo` : null };
}

function withTimeout(promise, ms, code = 'ETIMEDOUT') {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => {
      timer = setTimeout(() => reject(Object.assign(new Error('timeout'), { code })), ms);
    }),
  ]).finally(() => clearTimeout(timer));
}

/**
 * Membuat aplikasi Express. Semua dependensi disuntikkan (repo, storage, apiKey, meta)
 * supaya mudah diuji dengan implementasi in-memory.
 */
function createApp({ config, repo, storage, apiKey, meta, state, logger = console }) {
  if (!apiKey || apiKey.length < 16) throw new Error('API key minimal 16 karakter wajib dikonfigurasi');
  const apiKeyHash = sha256(apiKey);
  state = state || { dbReady: true, shuttingDown: false };
  const startedAt = Date.now();
  const app = express();

  app.disable('x-powered-by');
  app.set('trust proxy', config.trustProxy);

  const imgSrc = ["'self'", 'data:'];
  if (config.photoBucket) {
    imgSrc.push(`https://${config.photoBucket}.s3.${config.region}.amazonaws.com`);
    imgSrc.push(`https://${config.photoBucket}.s3.amazonaws.com`);
  }
  app.use(helmet({
    contentSecurityPolicy: {
      useDefaults: true,
      directives: {
        defaultSrc: ["'self'"],
        imgSrc,
        scriptSrc: ["'self'"],
        styleSrc: ["'self'"],
        connectSrc: ["'self'"],
        objectSrc: ["'none'"],
        frameAncestors: ["'none'"],
        upgradeInsecureRequests: null,
      },
    },
  }));

  // Request id + header yang menunjukkan instance mana yang melayani (bukti load balancing)
  app.use((req, res, next) => {
    req.id = crypto.randomUUID();
    res.set('X-Request-Id', req.id);
    res.set('X-Served-By', meta.instanceId);
    res.set('X-Served-AZ', meta.az);
    const t0 = process.hrtime.bigint();
    res.on('finish', () => {
      if (req.path === '/health') return; // health check ALB tiap 10 detik -> tidak perlu dicatat
      const ms = Number(process.hrtime.bigint() - t0) / 1e6;
      logger.log(JSON.stringify({
        t: new Date().toISOString(), level: 'info', msg: 'http', reqId: req.id, method: req.method,
        path: req.originalUrl.split('?')[0], status: res.statusCode, ms: Math.round(ms * 10) / 10,
        ip: req.ip, instance: meta.instanceId,
      }));
    });
    next();
  });

  // ---------- Health checks ----------
  // Liveness: TIDAK bergantung pada DB. Dipakai ALB/ASG supaya DB down tidak membuat
  // semua instance dianggap rusak lalu diganti massal (cascading failure).
  app.get('/health', (req, res) => {
    if (state.shuttingDown) return res.status(503).json({ status: 'shutting-down' });
    res.set('Cache-Control', 'no-store');
    return res.json({ status: 'ok', instanceId: meta.instanceId, az: meta.az, version: config.appVersion });
  });

  // Readiness: cek koneksi DB. Dipakai saat bootstrap (cfn-signal) dan monitoring.
  app.get('/health/ready', ah(async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const body = { instanceId: meta.instanceId, az: meta.az, version: config.appVersion, db: 'down' };
    if (!state.dbReady) return res.status(503).json({ ...body, status: 'not-ready', db: 'initializing' });
    try {
      await withTimeout(repo.ping(), 2000);
      return res.json({ ...body, status: 'ready', db: 'up' });
    } catch (err) {
      return res.status(503).json({ ...body, status: 'not-ready', error: err.code || err.message });
    }
  }));

  // ---------- API ----------
  const api = express.Router();
  const jsonError = (message) => ({ error: message });

  api.use(rateLimit({
    windowMs: 60 * 1000,
    limit: config.rateLimitPerMin,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: jsonError('terlalu banyak request, coba lagi sebentar lagi'),
  }));
  const writeLimiter = rateLimit({
    windowMs: 60 * 1000,
    limit: config.writeRateLimitPerMin,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    message: jsonError('terlalu banyak operasi tulis, coba lagi sebentar lagi'),
  });

  api.use(express.json({ limit: '10kb' }));
  api.use((req, res, next) => {
    res.set('Cache-Control', 'no-store');
    next();
  });

  function requireApiKey(req, res, next) {
    const provided = req.get('x-api-key');
    if (!provided) return next(new HttpError(401, 'API key diperlukan (header x-api-key)'));
    if (!crypto.timingSafeEqual(sha256(provided), apiKeyHash)) return next(new HttpError(403, 'API key tidak valid'));
    return next();
  }

  function requireDb(req, res, next) {
    if (!state.dbReady) return next(Object.assign(new Error('db not ready'), { code: 'DB_NOT_READY' }));
    return next();
  }

  function idParam(req) {
    const id = parseId(req.params.id);
    if (id === null) throw new HttpError(400, 'id harus bilangan bulat positif');
    return id;
  }

  api.get('/meta', (req, res) => {
    res.json({
      app: 'temubarang',
      version: config.appVersion,
      instanceId: meta.instanceId,
      az: meta.az,
      privateIp: meta.privateIp,
      uptimeSec: Math.round((Date.now() - startedAt) / 1000),
      db: { driver: repo.driver, ready: state.dbReady },
      storage: storage ? storage.kind : 'disabled',
      clientIp: req.ip,
      time: new Date().toISOString(),
    });
  });

  api.get('/items', requireDb, ah(async (req, res) => {
    const { errors, value } = parseListQuery(req.query);
    if (errors.length) throw new HttpError(400, 'query tidak valid', errors);
    const result = await repo.list(value);
    res.json({ total: result.total, limit: value.limit, offset: value.offset, items: result.items.map(publicItem) });
  }));

  api.get('/stats', requireDb, ah(async (req, res) => {
    res.json(await repo.stats());
  }));

  api.get('/items/:id', requireDb, ah(async (req, res) => {
    const item = await repo.get(idParam(req));
    if (!item) throw new HttpError(404, 'item tidak ditemukan');
    res.json(publicItem(item));
  }));

  api.post('/items', writeLimiter, requireApiKey, requireDb, ah(async (req, res) => {
    const { errors, value } = validateItem(req.body);
    if (errors.length) throw new HttpError(400, 'validasi gagal', errors);
    const item = await repo.create(value, { createdBy: meta.instanceId });
    res.status(201).location(`/api/items/${item.id}`).json(publicItem(item));
  }));

  api.patch('/items/:id', writeLimiter, requireApiKey, requireDb, ah(async (req, res) => {
    const id = idParam(req);
    const { errors, value } = validateItem(req.body, { partial: true });
    if (errors.length) throw new HttpError(400, 'validasi gagal', errors);
    const item = await repo.update(id, value);
    if (!item) throw new HttpError(404, 'item tidak ditemukan');
    res.json(publicItem(item));
  }));

  api.delete('/items/:id', writeLimiter, requireApiKey, requireDb, ah(async (req, res) => {
    const id = idParam(req);
    const item = await repo.get(id);
    if (!item) throw new HttpError(404, 'item tidak ditemukan');
    await repo.remove(id);
    if (item.photoKey && storage) {
      // Bucket memakai versioning: objek yang terhapus masih bisa dipulihkan (recovery).
      await storage.remove(item.photoKey).catch((err) => logger.error(`hapus foto gagal: ${err.message}`));
    }
    res.status(204).end();
  }));

  // ---------- Foto (S3) ----------
  const upload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: config.photoMaxBytes, files: 1, fields: 5, parts: 6 },
  });

  api.post('/items/:id/photo', writeLimiter, requireApiKey, requireDb, (req, res, next) => {
    // API key dicek SEBELUM file dibaca, jadi upload tanpa izin tidak membebani server
    if (!storage) return next(new HttpError(501, 'penyimpanan foto tidak dikonfigurasi'));
    return upload.single('photo')(req, res, next);
  }, ah(async (req, res) => {
    const id = idParam(req);
    if (!req.file) throw new HttpError(400, 'file foto wajib dikirim di field "photo" (multipart/form-data)');
    const kind = sniffImage(req.file.buffer);
    if (!kind) throw new HttpError(415, 'hanya menerima gambar JPEG, PNG, atau WEBP');
    const item = await repo.get(id);
    if (!item) throw new HttpError(404, 'item tidak ditemukan');
    const key = `items/${id}/${crypto.randomUUID()}.${kind.ext}`;
    await storage.put(key, req.file.buffer, kind.mime);
    const updated = await repo.setPhoto(id, key);
    if (item.photoKey) {
      await storage.remove(item.photoKey).catch((err) => logger.error(`hapus foto lama gagal: ${err.message}`));
    }
    res.status(201).json({ ...publicItem(updated), photo: { key, bytes: req.file.size, contentType: kind.mime } });
  }));

  api.get('/items/:id/photo', requireDb, ah(async (req, res) => {
    if (!storage) throw new HttpError(501, 'penyimpanan foto tidak dikonfigurasi');
    const item = await repo.get(idParam(req));
    if (!item || !item.photoKey) throw new HttpError(404, 'foto tidak ditemukan');
    const url = await storage.signedUrl(item.photoKey, 300);
    res.set('Cache-Control', 'no-store');
    res.redirect(302, url);
  }));

  api.use((req, res) => res.status(404).json(jsonError('endpoint tidak ditemukan')));

  app.use('/api', api);

  // ---------- Frontend statis ----------
  app.use(express.static(path.join(__dirname, '..', 'public'), { maxAge: '5m' }));
  app.use((req, res) => res.status(404).json(jsonError('tidak ditemukan')));

  // ---------- Error handler terpusat ----------
  // eslint-disable-next-line no-unused-vars
  app.use((err, req, res, next) => {
    let status = 500;
    let message = 'internal server error';
    let details;
    if (err instanceof HttpError) {
      ({ status, message, details } = err);
    } else if (err instanceof multer.MulterError) {
      status = err.code === 'LIMIT_FILE_SIZE' ? 413 : 400;
      message = err.code === 'LIMIT_FILE_SIZE'
        ? `ukuran foto maksimal ${Math.round(config.photoMaxBytes / 1024)} KB`
        : `upload tidak valid: ${err.code}`;
    } else if (err.type === 'entity.too.large') {
      status = 413;
      message = 'payload terlalu besar (maksimal 10 KB)';
    } else if (err.type === 'entity.parse.failed') {
      status = 400;
      message = 'JSON tidak valid';
    } else if (DB_DOWN_CODES.has(err.code) || err.fatal) {
      status = 503;
      message = 'database sedang tidak tersedia, silakan coba lagi';
      res.set('Retry-After', '5');
    }
    if (status >= 500) {
      logger.error(JSON.stringify({
        t: new Date().toISOString(), level: 'error', reqId: req.id, path: req.originalUrl,
        status, code: err.code, err: err.message,
      }));
    }
    const body = { error: message, requestId: req.id };
    if (details) body.details = details;
    res.status(status).json(body);
  });

  return app;
}

module.exports = { createApp, HttpError, DB_DOWN_CODES };
