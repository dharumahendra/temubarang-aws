'use strict';

const { loadConfig } = require('./config');
const { createApp } = require('./app');
const { MemoryRepo } = require('./repo/memory');
const { S3Storage, MemoryStorage } = require('./storage/s3');
const { getSecretJson, getSecureParameter, getInstanceMeta } = require('./aws');

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

function log(level, msg, extra = {}) {
  const line = JSON.stringify({ t: new Date().toISOString(), level, msg, ...extra });
  if (level === 'error') console.error(line);
  else console.log(line);
}

async function buildRepo(config) {
  if (config.dbDriver === 'memory') return new MemoryRepo();

  // eslint-disable-next-line global-require
  const { MysqlRepo } = require('./repo/mysql');
  let { dbUser: user, dbPassword: password } = config;
  if (config.dbSecretArn) {
    const secret = await getSecretJson(config.dbSecretArn, config.region);
    user = secret.username;
    password = secret.password;
  } else if (config.dbPasswordParam) {
    password = await getSecureParameter(config.dbPasswordParam, config.region);
  }
  if (!config.dbHost || !user || !password) throw new Error('konfigurasi DB tidak lengkap (DB_HOST/DB_SECRET_ARN/DB_PASSWORD_PARAM)');

  let ssl;
  if (config.dbSsl === 'insecure') {
    ssl = { rejectUnauthorized: false }; // hanya untuk MySQL lokal dengan sertifikat self-signed
  } else if (config.dbSsl !== 'false') {
    // CA bundle resmi Amazon RDS -> koneksi TLS terverifikasi (RDS juga mewajibkan TLS
    // lewat parameter require_secure_transport=1).
    // eslint-disable-next-line global-require
    const { ca } = require('aws-ssl-profiles');
    ssl = { ca, rejectUnauthorized: true, minVersion: 'TLSv1.2' };
  }
  return new MysqlRepo({
    host: config.dbHost, port: config.dbPort, user, password, database: config.dbName, ssl,
  });
}

async function resolveApiKey(config) {
  if (config.apiKey) return config.apiKey;
  if (config.apiKeySecretArn) return (await getSecretJson(config.apiKeySecretArn, config.region)).apiKey;
  if (config.apiKeyParam) return getSecureParameter(config.apiKeyParam, config.region);
  throw new Error('API key tidak dikonfigurasi (API_KEY, API_KEY_SECRET_ARN, atau API_KEY_PARAM)');
}

async function main() {
  const config = loadConfig();
  const meta = await getInstanceMeta();
  log('info', 'starting', { version: config.appVersion, instance: meta.instanceId, az: meta.az });

  const apiKey = await resolveApiKey(config);
  const repo = await buildRepo(config);
  let storage = null;
  if (config.photoBucket) storage = new S3Storage({ bucket: config.photoBucket, region: config.region });
  else if (config.dbDriver === 'memory') storage = new MemoryStorage();

  const state = { dbReady: false, shuttingDown: false };
  const app = createApp({ config, repo, storage, apiKey, meta, state });
  const server = app.listen(config.port, () => log('info', 'listening', { port: config.port }));
  server.keepAliveTimeout = 65 * 1000; // > idle timeout ALB (60 dtk) untuk mencegah 502
  server.headersTimeout = 66 * 1000;

  // Inisialisasi skema DB di background dengan retry, supaya aplikasi tetap hidup
  // (liveness OK) walaupun RDS belum siap / sedang reboot saat instance boot.
  (async () => {
    for (let attempt = 1; !state.shuttingDown; attempt += 1) {
      try {
        await repo.init();
        state.dbReady = true;
        log('info', 'database ready', { attempt });
        return;
      } catch (err) {
        log('error', 'database init failed, retrying', { attempt, code: err.code, err: err.message });
        await sleep(Math.min(30000, 2000 * attempt));
      }
    }
  })();

  // Graceful shutdown: saat ASG menghentikan instance, ALB melakukan deregistration
  // (connection draining) dan aplikasi menyelesaikan request yang sedang berjalan.
  const shutdown = (signal) => {
    if (state.shuttingDown) return;
    state.shuttingDown = true;
    log('info', 'shutting down', { signal });
    server.close(async () => {
      await repo.close().catch(() => {});
      process.exit(0);
    });
    setTimeout(() => process.exit(0), 15000).unref();
  };
  process.on('SIGTERM', () => shutdown('SIGTERM'));
  process.on('SIGINT', () => shutdown('SIGINT'));
}

main().catch((err) => {
  log('error', 'fatal startup error', { err: err.message });
  process.exit(1);
});
