// Monitor ketersediaan: memanggil endpoint terus-menerus selama skenario kegagalan,
// mencatat status, latensi, dan instance yang melayani. Berhenti saat --stop-file muncul.
// Pakai: node tests/e2e/monitor.mjs --path /api/items?limit=1 --interval 500 --out raw.jsonl --stop-file stop.flag
import { appendFileSync, existsSync, writeFileSync, readFileSync } from 'node:fs';
import { BASE_URL } from './lib.mjs';

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, arr) => {
  if (a.startsWith('--')) acc.push([a.slice(2), arr[i + 1]]);
  return acc;
}, []));
const path = args.path || '/api/items?limit=1';
const interval = Number(args.interval || 500);
const maxSec = Number(args['max-sec'] || 1200);
const out = args.out || 'monitor.jsonl';
const stopFile = args['stop-file'] || 'monitor.stop';
const healthPath = args['health-path'] || '';

writeFileSync(out, '');
const t0 = Date.now();
let seq = 0;

async function probe(p) {
  const start = performance.now();
  try {
    const res = await fetch(BASE_URL + p, { signal: AbortSignal.timeout(5000), headers: { 'User-Agent': 'temubarang-monitor' } });
    await res.arrayBuffer();
    return { s: res.status, ms: Math.round(performance.now() - start), by: res.headers.get('x-served-by') || '-' };
  } catch (err) {
    return { s: 0, ms: Math.round(performance.now() - start), by: '-', e: err.cause?.code || err.name };
  }
}

while (!existsSync(stopFile) && (Date.now() - t0) / 1000 < maxSec) {
  const tick = Date.now();
  seq += 1;
  const main = await probe(path);
  const rec = { t: new Date(tick).toISOString(), n: seq, ...main };
  if (healthPath) {
    const h = await probe(healthPath);
    rec.hs = h.s;
  }
  appendFileSync(out, JSON.stringify(rec) + '\n');
  const wait = interval - (Date.now() - tick);
  if (wait > 0) await new Promise((r) => setTimeout(r, wait));
}

const rows = readFileSync(out, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l));
const ok = rows.filter((r) => r.s >= 200 && r.s < 400).length;
console.log(JSON.stringify({ total: rows.length, ok, availability: rows.length ? +(100 * ok / rows.length).toFixed(2) : 0 }));
