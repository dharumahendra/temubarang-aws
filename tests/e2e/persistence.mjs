// Uji persistensi data: seed data + foto, lalu verifikasi setelah kejadian destruktif
// (semua EC2 diganti, RDS reboot, dll.).
// Pakai:
//   node tests/e2e/persistence.mjs seed
//   node tests/e2e/persistence.mjs verify "setelah instance refresh" 02-persistence-2-instance-refresh.md
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { http, Evidence, makePng, photoForm, sha256, API_KEY } from './lib.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const STATE = resolve(here, '.state.json');
const [mode = 'seed', label = '', outFile = ''] = process.argv.slice(2);
const FIELDS = ['title', 'type', 'status', 'location', 'contact', 'description', 'occurredOn'];

if (mode === 'seed') {
  const ev = new Evidence('02-persistence-1-seed.md', 'Uji Persistensi - Tahap 1: Seed data',
    'Membuat data penanda (3 laporan + foto). Data ini diverifikasi ulang setelah setiap kejadian destruktif.');
  const marker = `P-${Date.now().toString(36).toUpperCase()}`;
  const samples = [
    { title: `Tas ransel hitam [${marker}]`, type: 'lost', location: 'Gedung SGLC', contact: 'Pos satpam SGLC', description: 'Berisi laptop dan charger', occurredOn: '2026-12-07', color: [30, 41, 59] },
    { title: `Kacamata minus bingkai bulat [${marker}]`, type: 'found', location: 'Masjid kampus', contact: 'Takmir masjid', description: 'Ditemukan di rak sepatu', occurredOn: '2026-12-08', color: [29, 111, 184] },
    { title: `Botol minum stainless hijau [${marker}]`, type: 'found', location: 'Lapangan basket', contact: 'Sekretariat UKM', description: '', occurredOn: '2026-12-09', color: [22, 128, 61] },
  ];
  const items = [];
  for (const s of samples) {
    const { color, ...body } = s;
    let r = await http('POST', '/api/items', { body, key: API_KEY });
    ev.check(`Buat laporan "${body.title}"`, r.status === 201, r, `id=${r.json?.id} dicatat oleh ${r.json?.createdBy}`);
    const id = r.json?.id;
    const png = makePng(200, 120, color);
    r = await http('POST', `/api/items/${id}/photo`, { raw: photoForm(png), key: API_KEY });
    ev.check(`Unggah foto laporan #${id} ke S3`, r.status === 201, r, `sha256=${sha256(png).slice(0, 16)}...`);
    items.push({ id, expected: { ...body, status: 'open' }, photoSha: sha256(png), createdBy: r.json?.createdBy });
  }
  const r = await http('PATCH', `/api/items/${items[1].id}`, { body: { status: 'claimed' }, key: API_KEY });
  ev.check(`Ubah status laporan #${items[1].id} -> claimed`, r.status === 200, r);
  items[1].expected.status = 'claimed';
  writeFileSync(STATE, JSON.stringify({ marker, created: new Date().toISOString(), items }, null, 2));
  ev.note(`- Penanda run: \`${marker}\``, `- ID data uji: ${items.map((i) => `#${i.id}`).join(', ')}`);
  ev.save();
  process.exit(ev.failed ? 1 : 0);
}

if (mode === 'verify') {
  if (!existsSync(STATE)) throw new Error('jalankan "seed" terlebih dahulu');
  const state = JSON.parse(readFileSync(STATE, 'utf8'));
  const ev = new Evidence(outFile || '02-persistence-verify.md', `Uji Persistensi - Verifikasi ${label}`,
    `Memastikan data penanda \`${state.marker}\` (dibuat ${state.created}) masih utuh ${label}.`);
  const servedBy = new Set();
  for (const it of state.items) {
    const r = await http('GET', `/api/items/${it.id}`);
    if (r.headers?.['x-served-by']) servedBy.add(r.headers['x-served-by']);
    const diffs = r.json ? FIELDS.filter((f) => (r.json[f] ?? '') !== (it.expected[f] ?? '')) : ['(tidak ada respons)'];
    ev.check(`Laporan #${it.id} masih ada & semua field identik`, r.status === 200 && diffs.length === 0, r,
      diffs.length ? `beda: ${diffs.join(',')}` : `dicatat awal oleh ${it.createdBy}, kini dilayani ${r.headers?.['x-served-by']}`);
    const p = await http('GET', `/api/items/${it.id}/photo`);
    const img = p.headers?.location ? await http('GET', p.headers.location) : p;
    ev.check(`Foto laporan #${it.id} di S3 masih utuh (sha256 sama)`, img.status === 200 && sha256(img.buf) === it.photoSha, img,
      `sha256=${img.buf ? sha256(img.buf).slice(0, 16) : '-'}...`);
  }
  const list = await http('GET', `/api/items?q=${encodeURIComponent(state.marker)}`);
  ev.check('Pencarian penanda mengembalikan ketiga laporan', list.status === 200 && list.json?.total === state.items.length, list,
    `total=${list.json?.total}`);
  ev.note(`- Instance yang melayani verifikasi: ${[...servedBy].join(', ') || '-'}`);
  ev.save();
  process.exit(ev.failed ? 1 : 0);
}

console.error('mode harus seed atau verify');
process.exit(2);
