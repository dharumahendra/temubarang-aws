// Uji fungsional seluruh endpoint API pada deployment.
// Pakai: BASE_URL=https://xxxx.cloudfront.net API_KEY=... node tests/e2e/functional.mjs
import { http, Evidence, makePng, photoForm, sha256, API_KEY, BASE_URL } from './lib.mjs';

const ev = new Evidence('01-functional.md', 'Bukti Uji Fungsional API',
  'Menguji semua endpoint (health, CRUD, filter, foto S3, statistik) serta distribusi load balancer.');
const run = Date.now().toString(36);

let r = await http('GET', '/health');
ev.check('GET /health (liveness)', r.status === 200 && r.json?.status === 'ok', r, `instance=${r.json?.instanceId} az=${r.json?.az}`);

r = await http('GET', '/health/ready');
ev.check('GET /health/ready (readiness + koneksi RDS)', r.status === 200 && r.json?.db === 'up', r, `db=${r.json?.db}`);

r = await http('GET', '/api/meta');
const storageOn = r.json?.storage === 's3' || r.json?.storage === 'memory';
ev.check('GET /api/meta (info instance & dependensi)', r.status === 200 && r.json?.app === 'temubarang', r,
  `version=${r.json?.version} storage=${r.json?.storage}`);

r = await http('GET', '/');
ev.check('GET / (frontend statis)', r.status === 200 && r.headers['content-type']?.includes('text/html'), r);

const lost = {
  title: `Dompet kulit coklat [${run}]`, type: 'lost', location: 'Perpustakaan pusat lt. 2',
  contact: 'dharu@example.com', description: 'Berisi KTM dan kartu e-money', occurredOn: '2026-12-08',
};
r = await http('POST', '/api/items', { body: lost, key: API_KEY });
const lostId = r.json?.id;
ev.check('POST /api/items (laporan barang hilang)', r.status === 201 && lostId > 0, r, `id=${lostId} createdBy=${r.json?.createdBy}`);

const found = {
  title: `Kunci motor gantungan biru [${run}]`, type: 'found', location: 'Parkiran Fakultas Teknik',
  contact: 'Pos satpam FT', occurredOn: '2026-12-09',
};
r = await http('POST', '/api/items', { body: found, key: API_KEY });
const foundId = r.json?.id;
ev.check('POST /api/items (laporan barang ditemukan)', r.status === 201 && foundId > 0, r, `id=${foundId}`);

r = await http('GET', '/api/items?limit=20');
ev.check('GET /api/items (daftar)', r.status === 200 && r.json?.items.some((i) => i.id === lostId) && r.json.items.some((i) => i.id === foundId), r,
  `total=${r.json?.total}`);

r = await http('GET', `/api/items?type=found&q=${encodeURIComponent(run)}`);
ev.check('GET /api/items?type=found&q=... (filter + pencarian)', r.status === 200 && r.json?.total === 1 && r.json.items[0].id === foundId, r,
  `total=${r.json?.total}`);

r = await http('GET', `/api/items/${lostId}`);
ev.check('GET /api/items/:id (detail)', r.status === 200 && r.json?.title === lost.title, r);

r = await http('PATCH', `/api/items/${foundId}`, { body: { status: 'claimed' }, key: API_KEY });
ev.check('PATCH /api/items/:id (ubah status -> claimed)', r.status === 200 && r.json?.status === 'claimed', r, `status=${r.json?.status}`);

if (storageOn) {
  const png = makePng(160, 96, [180, 71, 31]);
  r = await http('POST', `/api/items/${lostId}/photo`, { raw: photoForm(png), key: API_KEY });
  ev.check('POST /api/items/:id/photo (unggah foto ke S3)', r.status === 201 && r.json?.hasPhoto === true, r,
    `key=${r.json?.photo?.key} bytes=${r.json?.photo?.bytes}`);

  r = await http('GET', `/api/items/${lostId}/photo`);
  const loc = r.headers?.location || '';
  ev.check('GET /api/items/:id/photo (redirect ke presigned URL)', r.status === 302 && loc.includes('X-Amz-Signature'), r,
    `host=${loc ? new URL(loc).host : '-'}`);

  const img = await http('GET', loc);
  ev.check('Unduh foto via presigned URL S3 (isi identik)', img.status === 200 && sha256(img.buf) === sha256(png), img,
    `sha256 cocok=${img.buf ? sha256(img.buf) === sha256(png) : false}`);
} else {
  ev.note('- Penyimpanan foto tidak aktif pada target ini, uji foto dilewati.');
}

r = await http('GET', '/api/stats');
ev.check('GET /api/stats (statistik)', r.status === 200 && r.json?.total >= 2, r,
  `total=${r.json?.total} claimed=${r.json?.byStatus?.claimed}`);

r = await http('DELETE', `/api/items/${foundId}`, { key: API_KEY });
ev.check('DELETE /api/items/:id', r.status === 204, r);
r = await http('GET', `/api/items/${foundId}`);
ev.check('GET item yang sudah dihapus -> 404', r.status === 404, r);

// Distribusi load balancer: 30 request, lihat instance mana yang melayani
const seen = {};
for (let i = 0; i < 30; i += 1) {
  const m = await http('GET', '/api/meta');
  const id = m.json?.instanceId || `ERR-${m.status}`;
  seen[id] = (seen[id] || 0) + 1;
}
const dist = Object.entries(seen).map(([k, v]) => `${k}: ${v}`).join(', ');
ev.check('30x GET /api/meta -> dilayani >= 2 instance EC2 (load balancing)', Object.keys(seen).filter((k) => k.startsWith('i-')).length >= 2,
  null, dist);
ev.note(`- Distribusi 30 request ke instance: ${dist}`);
ev.note(`- Item uji yang dibiarkan tersimpan untuk demo: #${lostId}`);

ev.save();
console.log(`(target ${BASE_URL})`);
process.exit(ev.failed ? 1 : 0);
