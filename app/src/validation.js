'use strict';

const TYPES = ['lost', 'found'];
const STATUSES = ['open', 'claimed', 'closed'];
const TEXT_FIELDS = {
  title: { min: 3, max: 120, required: true },
  description: { min: 0, max: 1000, required: false },
  location: { min: 2, max: 120, required: true },
  contact: { min: 3, max: 120, required: true },
};
const ALLOWED_FIELDS = new Set([...Object.keys(TEXT_FIELDS), 'type', 'status', 'occurredOn']);

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function isValidDate(s) {
  if (typeof s !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return false;
  const d = new Date(`${s}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === s;
}

/**
 * Validasi payload item. `partial: true` untuk PATCH (semua field opsional, minimal satu).
 * Mengembalikan { errors: string[], value: object } - value hanya berisi field yang lolos validasi.
 */
function validateItem(body, { partial = false } = {}) {
  const errors = [];
  const value = {};

  if (!isPlainObject(body)) return { errors: ['body harus berupa objek JSON'], value };

  for (const key of Object.keys(body)) {
    if (!ALLOWED_FIELDS.has(key)) errors.push(`field tidak dikenal: ${key}`);
  }

  for (const [key, rule] of Object.entries(TEXT_FIELDS)) {
    if (body[key] === undefined || body[key] === null) {
      if (!partial && rule.required) errors.push(`${key} wajib diisi`);
      continue;
    }
    if (typeof body[key] !== 'string') {
      errors.push(`${key} harus berupa string`);
      continue;
    }
    const v = body[key].trim();
    if (v.length < rule.min || v.length > rule.max) {
      errors.push(`${key} harus ${rule.min}-${rule.max} karakter`);
      continue;
    }
    value[key] = v;
  }

  if (body.type === undefined) {
    if (!partial) errors.push(`type wajib diisi (${TYPES.join('/')})`);
  } else if (!TYPES.includes(body.type)) {
    errors.push(`type harus salah satu dari: ${TYPES.join(', ')}`);
  } else {
    value.type = body.type;
  }

  if (body.status !== undefined) {
    if (!STATUSES.includes(body.status)) errors.push(`status harus salah satu dari: ${STATUSES.join(', ')}`);
    else value.status = body.status;
  } else if (!partial) {
    value.status = 'open';
  }

  if (body.occurredOn !== undefined && body.occurredOn !== null) {
    if (!isValidDate(body.occurredOn)) {
      errors.push('occurredOn harus tanggal valid berformat YYYY-MM-DD');
    } else if (body.occurredOn > new Date().toISOString().slice(0, 10)) {
      errors.push('occurredOn tidak boleh di masa depan');
    } else {
      value.occurredOn = body.occurredOn;
    }
  }

  if (partial && errors.length === 0 && Object.keys(value).length === 0) {
    errors.push('tidak ada field yang diubah');
  }

  return { errors, value };
}

/** ID harus bilangan bulat positif (mencegah input aneh seperti "1 OR 1=1"). */
function parseId(raw) {
  return typeof raw === 'string' && /^[1-9]\d{0,9}$/.test(raw) ? Number(raw) : null;
}

function parseListQuery(query = {}) {
  const errors = [];
  const out = { limit: 50, offset: 0 };
  if (query.type !== undefined) {
    if (!TYPES.includes(query.type)) errors.push(`type harus salah satu dari: ${TYPES.join(', ')}`);
    else out.type = query.type;
  }
  if (query.status !== undefined) {
    if (!STATUSES.includes(query.status)) errors.push(`status harus salah satu dari: ${STATUSES.join(', ')}`);
    else out.status = query.status;
  }
  if (query.q !== undefined) {
    if (typeof query.q !== 'string' || query.q.length > 100) errors.push('q maksimal 100 karakter');
    else if (query.q.trim()) out.q = query.q.trim();
  }
  if (query.limit !== undefined) {
    const n = Number(query.limit);
    if (!Number.isInteger(n) || n < 1 || n > 100) errors.push('limit harus 1-100');
    else out.limit = n;
  }
  if (query.offset !== undefined) {
    const n = Number(query.offset);
    if (!Number.isInteger(n) || n < 0 || n > 100000) errors.push('offset harus 0-100000');
    else out.offset = n;
  }
  return { errors, value: out };
}

/** Deteksi tipe gambar dari magic bytes, bukan dari header Content-Type yang bisa dipalsukan. */
function sniffImage(buf) {
  if (!Buffer.isBuffer(buf) || buf.length < 12) return null;
  if (buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return { ext: 'jpg', mime: 'image/jpeg' };
  if (buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) {
    return { ext: 'png', mime: 'image/png' };
  }
  if (buf.toString('ascii', 0, 4) === 'RIFF' && buf.toString('ascii', 8, 12) === 'WEBP') {
    return { ext: 'webp', mime: 'image/webp' };
  }
  return null;
}

module.exports = { TYPES, STATUSES, validateItem, parseId, parseListQuery, sniffImage, isValidDate };
