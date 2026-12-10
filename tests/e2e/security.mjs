// Uji keamanan level aplikasi & edge (autentikasi, validasi, injeksi, upload, header, HTTPS, bypass ALB, rate limit).
// Pakai: BASE_URL=... API_KEY=... [ALB_DNS=...] node tests/e2e/security.mjs
import { http, Evidence, makePng, photoForm, API_KEY, BASE_URL } from './lib.mjs';

const ev = new Evidence('03-security-app.md', 'Bukti Uji Keamanan (Aplikasi & Edge)',
  'Menguji kontrol keamanan yang terlihat dari sisi klien. Kontrol level infrastruktur ada di `03-security-infra.md`.');
const ITEM = { title: 'Payung hitam lipat', type: 'found', location: 'Kantin pusat', contact: 'Pos satpam' };

// --- Autentikasi & otorisasi ---
let r = await http('POST', '/api/items', { body: ITEM });
ev.check('POST tanpa API key ditolak', r.status === 401, r, r.json?.error);
r = await http('POST', '/api/items', { body: ITEM, key: 'kunci-palsu-1234567890abcdef' });
ev.check('POST dengan API key salah ditolak', r.status === 403, r, r.json?.error);
r = await http('DELETE', '/api/items/1');
ev.check('DELETE tanpa API key ditolak', r.status === 401, r);
r = await http('PATCH', '/api/items/1', { body: { status: 'closed' }, key: 'x' });
ev.check('PATCH dengan API key salah ditolak', r.status === 403, r);

// --- Validasi input / mass assignment ---
r = await http('POST', '/api/items', { body: { ...ITEM, id: 1, createdBy: 'penyusup', photoKey: '../../etc/passwd' }, key: API_KEY });
ev.check('Mass assignment (field id/createdBy/photoKey) ditolak', r.status === 400, r, (r.json?.details || []).join('; '));
r = await http('POST', '/api/items', { body: { title: 'x', type: 'stolen' }, key: API_KEY });
ev.check('Payload tidak valid -> 400 + detail error', r.status === 400 && Array.isArray(r.json?.details), r, (r.json?.details || []).join('; '));
r = await http('POST', '/api/items', { raw: '{"title": "rusak"', key: API_KEY, headers: { 'Content-Type': 'application/json' } });
ev.check('JSON rusak -> 400', r.status === 400, r, r.json?.error);
r = await http('POST', '/api/items', { body: { ...ITEM, description: 'A'.repeat(50000) }, key: API_KEY });
ev.check('Body > 10 KB -> 413', r.status === 413, r, r.json?.error);

// --- Injeksi SQL ---
r = await http('GET', `/api/items/${encodeURIComponent('1 OR 1=1')}`);
ev.check('SQLi pada path id (1 OR 1=1) -> 400', r.status === 400, r, r.json?.error);
const sqli = { ...ITEM, title: "Botol'); DROP TABLE items; --", description: "' OR '1'='1" };
r = await http('POST', '/api/items', { body: sqli, key: API_KEY });
const sqliId = r.json?.id;
ev.check('Payload SQLi disimpan sebagai teks biasa (parameterized query)', r.status === 201 && r.json?.title === sqli.title, r, `id=${sqliId}`);
r = await http('GET', '/api/items?limit=5');
ev.check('Tabel tetap utuh setelah payload DROP TABLE', r.status === 200 && r.json?.total >= 1, r, `total=${r.json?.total}`);
r = await http('GET', `/api/items?q=${encodeURIComponent("zzz' OR '1'='1' -- ")}`);
ev.check("SQLi pada pencarian (q=zzz' OR '1'='1' --) tidak membocorkan data", r.status === 200 && r.json?.total === 0, r, `total=${r.json?.total}`);

// --- XSS ---
const lt = String.fromCharCode(60);
const xss = { ...ITEM, title: `${lt}b onmouseover=x()>tebal${lt}/b>`, description: `${lt}img src=x onerror=x()>` };
r = await http('POST', '/api/items', { body: xss, key: API_KEY });
const xssId = r.json?.id;
ev.check('Payload XSS disimpan apa adanya sebagai data JSON (bukan HTML)', r.status === 201 && r.headers['content-type']?.includes('application/json'), r, `id=${xssId}`);
r = await http('GET', '/');
const csp = r.headers['content-security-policy'] || '';
ev.check("CSP membatasi script hanya dari origin sendiri (script-src 'self')", csp.includes("script-src 'self'") && !csp.includes('unsafe-inline'), r);

// --- Upload file ---
if (sqliId) {
  const fake = Buffer.from(`${lt}html>${lt}body>bukan gambar, hanya teks${lt}/body>${lt}/html>`);
  r = await http('POST', `/api/items/${sqliId}/photo`, { raw: photoForm(fake, 'palsu.png', 'image/png'), key: API_KEY });
  ev.check('File HTML yang menyamar sebagai .png ditolak (cek magic bytes)', r.status === 415, r, r.json?.error);
  const big = Buffer.concat([makePng(8, 8), Buffer.alloc(2.5 * 1024 * 1024, 7)]);
  r = await http('POST', `/api/items/${sqliId}/photo`, { raw: photoForm(big, 'besar.png'), key: API_KEY, timeoutMs: 60000 });
  ev.check('Foto > 2 MB ditolak', r.status === 413, r, r.json?.error);
  r = await http('POST', `/api/items/${sqliId}/photo`, { raw: photoForm(makePng(8, 8), 'a.png') });
  ev.check('Upload foto tanpa API key ditolak', r.status === 401, r);
}

// --- Header keamanan ---
r = await http('GET', '/api/items?limit=1');
const h = r.headers || {};
ev.check('Header keamanan: nosniff, X-Frame-Options, HSTS, tanpa X-Powered-By',
  h['x-content-type-options'] === 'nosniff' && Boolean(h['x-frame-options']) && Boolean(h['strict-transport-security']) && !h['x-powered-by'],
  r, `x-frame-options=${h['x-frame-options']}`);
ev.check('Respons API tidak di-cache (Cache-Control: no-store)', (h['cache-control'] || '').includes('no-store'), r, h['cache-control']);

// --- HTTPS & bypass ALB ---
if (BASE_URL.startsWith('https://')) {
  r = await http('GET', BASE_URL.replace('https://', 'http://') + '/health');
  ev.check('HTTP dialihkan ke HTTPS oleh CloudFront', [301, 302, 307, 308].includes(r.status) && (r.headers.location || '').startsWith('https://'), r,
    `location=${r.headers?.location}`);
}
if (process.env.ALB_DNS) {
  r = await http('GET', `http://${process.env.ALB_DNS}/health`, { timeoutMs: 8000 });
  ev.check('Akses langsung ke ALB (melewati CloudFront) diblokir', r.status === 0 || r.status === 403, r,
    r.status === 0 ? `koneksi gagal: ${r.error} (security group hanya menerima prefix list CloudFront)` : r.json?.error);
  r = await http('GET', `http://${process.env.ALB_DNS}/api/items`, { timeoutMs: 8000, headers: { 'X-Origin-Verify': 'tebakan-acak' } });
  ev.check('Akses ALB dengan header X-Origin-Verify palsu tetap diblokir', r.status === 0 || r.status === 403, r,
    r.status === 0 ? `koneksi gagal: ${r.error}` : r.json?.error);
}

// --- Bersihkan data uji ---
for (const id of [sqliId, xssId].filter(Boolean)) await http('DELETE', `/api/items/${id}`, { key: API_KEY });

// --- Rate limiting (terakhir, karena memblokir IP penguji selama 1 menit) ---
const statuses = [];
let sample429 = null;
for (let batch = 0; batch < 10; batch += 1) {
  const res = await Promise.all(Array.from({ length: 10 }, () => http('POST', '/api/items', { body: ITEM })));
  for (const x of res) {
    statuses.push(x.status);
    if (x.status === 429 && !sample429) sample429 = x;
  }
}
const count = (c) => statuses.filter((s) => s === c).length;
ev.check('Rate limiting operasi tulis: 100 request beruntun -> sebagian 429', count(429) > 0, sample429,
  `401=${count(401)}, 429=${count(429)}, lainnya=${statuses.length - count(401) - count(429)}`);
ev.note('- Rate limit dihitung per instance (memory store). Dengan 2 instance di belakang ALB, kuota efektif menjadi ~2x. Untuk produksi, store terpusat (mis. ElastiCache) atau AWS WAF rate-based rule lebih tepat.');

ev.save();
process.exit(ev.failed ? 1 : 0);
