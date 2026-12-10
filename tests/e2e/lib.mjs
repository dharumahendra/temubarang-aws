// Utilitas pengujian end-to-end terhadap deployment TemuBarang.
// Setiap langkah dicatat (request + response) ke file Markdown di docs/evidence/.
import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { deflateSync, crc32 } from 'node:zlib';
import { createHash } from 'node:crypto';

const here = dirname(fileURLToPath(import.meta.url));
export const EVIDENCE_DIR = resolve(here, '..', '..', 'docs', 'evidence');

export const BASE_URL = (process.env.BASE_URL || 'http://localhost:3000').replace(/\/$/, '');
export const API_KEY = process.env.API_KEY || '';

export function mask(s) {
  if (!s) return s;
  let out = String(s);
  if (API_KEY) out = out.split(API_KEY).join(`****${API_KEY.slice(-4)}`);
  // sembunyikan tanda tangan presigned URL di log bukti
  out = out.replace(/(X-Amz-(Signature|Credential|Security-Token)=)[^&\s"]+/g, '$1<disamarkan>');
  return out;
}

export const sha256 = (buf) => createHash('sha256').update(buf).digest('hex');

/** Kirim HTTP request dan kembalikan ringkasan respons. */
export async function http(method, path, { body, key, headers = {}, raw, base = BASE_URL, timeoutMs = 15000, redirect = 'manual' } = {}) {
  const h = { 'User-Agent': 'temubarang-e2e/1.0', ...headers };
  if (key) h['x-api-key'] = key;
  let payload = raw;
  if (body !== undefined) {
    h['Content-Type'] = 'application/json';
    payload = JSON.stringify(body);
  }
  const url = path.startsWith('http') ? path : base + path;
  const t0 = performance.now();
  try {
    const res = await fetch(url, { method, headers: h, body: payload, redirect, signal: AbortSignal.timeout(timeoutMs) });
    const buf = Buffer.from(await res.arrayBuffer());
    const ms = Math.round(performance.now() - t0);
    let json = null;
    const text = buf.toString('utf8');
    try { json = JSON.parse(text); } catch { /* bukan JSON */ }
    return { ok: true, method, url, reqHeaders: h, reqBody: payload, status: res.status, headers: Object.fromEntries(res.headers), json, text, buf, ms };
  } catch (err) {
    return { ok: false, method, url, reqHeaders: h, status: 0, error: err.cause?.code || err.name || err.message, ms: Math.round(performance.now() - t0) };
  }
}

/** Pencatat bukti uji: menyimpan langkah, hasil PASS/FAIL, dan detail request/response. */
export class Evidence {
  constructor(file, title, intro = '') {
    this.file = resolve(EVIDENCE_DIR, file);
    this.title = title;
    this.intro = intro;
    this.steps = [];
    this.notes = [];
    this.started = new Date();
  }

  note(md) { this.notes.push(md); }

  check(name, passed, res, extra = '') {
    this.steps.push({ name, passed: Boolean(passed), res, extra });
    const mark = passed ? 'PASS' : 'FAIL';
    const info = res ? ` -> ${res.status || res.error} (${res.ms} ms)` : '';
    console.log(`[${mark}] ${name}${info}${extra ? ` | ${extra}` : ''}`);
    return passed;
  }

  get failed() { return this.steps.filter((s) => !s.passed).length; }

  save() {
    mkdirSync(dirname(this.file), { recursive: true });
    const pass = this.steps.length - this.failed;
    const lines = [
      `# ${this.title}`, '',
      `- Waktu uji: ${this.started.toISOString()} (UTC)`,
      `- Target: \`${BASE_URL}\``,
      `- Hasil: **${pass}/${this.steps.length} PASS**`, '',
    ];
    if (this.intro) lines.push(this.intro, '');
    lines.push('| # | Skenario | Hasil | Status HTTP | Waktu | Keterangan |', '|---|---|---|---|---|---|');
    this.steps.forEach((s, i) => {
      const st = s.res ? (s.res.status || s.res.error || '-') : '-';
      const ms = s.res && s.res.ms !== undefined ? `${s.res.ms} ms` : '-';
      lines.push(`| ${i + 1} | ${s.name} | ${s.passed ? 'PASS' : '**FAIL**'} | ${st} | ${ms} | ${mask(s.extra).replace(/\|/g, '\\|')} |`);
    });
    if (this.notes.length) lines.push('', '## Catatan', '', ...this.notes);
    lines.push('', '## Log request / response', '');
    this.steps.forEach((s, i) => {
      if (!s.res || !s.res.method) return;
      lines.push(`### ${i + 1}. ${s.name}`, '', '```http');
      lines.push(`${s.res.method} ${mask(s.res.url)}`);
      for (const [k, v] of Object.entries(s.res.reqHeaders || {})) {
        if (k.toLowerCase() === 'user-agent') continue;
        lines.push(`${k}: ${mask(v)}`);
      }
      if (typeof s.res.reqBody === 'string') lines.push('', mask(s.res.reqBody.slice(0, 400)) + (s.res.reqBody.length > 400 ? ` ...(${s.res.reqBody.length} byte)` : ''));
      else if (s.res.reqBody) lines.push('', '<multipart/form-data>');
      lines.push('', s.res.status ? `HTTP ${s.res.status}` : `ERROR ${s.res.error}`);
      const show = ['content-type', 'location', 'x-served-by', 'x-served-az', 'retry-after', 'ratelimit', 'ratelimit-policy',
        'strict-transport-security', 'content-security-policy', 'x-content-type-options', 'x-frame-options', 'x-cache', 'via'];
      for (const k of show) if (s.res.headers && s.res.headers[k]) lines.push(`${k}: ${mask(s.res.headers[k])}`);
      if (s.res.text) {
        const ct = (s.res.headers && s.res.headers['content-type']) || '';
        const bodyText = ct.includes('json') && s.res.json ? JSON.stringify(s.res.json, null, 2) : s.res.text;
        if (ct.startsWith('image/')) lines.push('', `<${s.res.buf.length} byte gambar, sha256=${sha256(s.res.buf).slice(0, 16)}...>`);
        else lines.push('', mask(bodyText.slice(0, 900)) + (bodyText.length > 900 ? '\n...(dipotong)' : ''));
      }
      lines.push('```', '');
    });
    writeFileSync(this.file, lines.join('\n'), 'utf8');
    console.log(`\nBukti tersimpan: ${this.file}\nHasil: ${pass}/${this.steps.length} PASS`);
  }
}

/** Membuat PNG valid (warna solid + pola sederhana) tanpa dependensi eksternal. */
export function makePng(width = 96, height = 64, rgb = [15, 118, 110]) {
  const rows = [];
  for (let y = 0; y < height; y += 1) {
    const row = Buffer.alloc(1 + width * 3);
    for (let x = 0; x < width; x += 1) {
      const stripe = ((x + y) >> 3) % 2 === 0;
      row[1 + x * 3] = stripe ? rgb[0] : 255 - rgb[0] / 2;
      row[2 + x * 3] = stripe ? rgb[1] : 255 - rgb[1] / 2;
      row[3 + x * 3] = stripe ? rgb[2] : 255 - rgb[2] / 2;
    }
    rows.push(row);
  }
  const chunk = (type, data) => {
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
    const td = Buffer.concat([Buffer.from(type, 'ascii'), data]);
    const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td) >>> 0);
    return Buffer.concat([len, td, crc]);
  };
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0); ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8; ihdr[9] = 2; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr), chunk('IDAT', deflateSync(Buffer.concat(rows))), chunk('IEND', Buffer.alloc(0)),
  ]);
}

export function photoForm(buf, name = 'foto.png', type = 'image/png') {
  const fd = new FormData();
  fd.append('photo', new Blob([buf], { type }), name);
  return fd;
}

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
