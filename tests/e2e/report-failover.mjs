// Menyusun bukti uji kegagalan/pemulihan (Markdown) dari log monitor + log kejadian infrastruktur.
// Pakai: node tests/e2e/report-failover.mjs --raw m.jsonl --events ev.jsonl --out 04-x.md --title "..." --intro "..." [--extra extra.md]
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { EVIDENCE_DIR, BASE_URL } from './lib.mjs';

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, arr) => {
  if (a.startsWith('--')) acc.push([a.slice(2), arr[i + 1]]);
  return acc;
}, []));

const readJsonl = (f) => (existsSync(f) ? readFileSync(f, 'utf8').replace(/^﻿/, '').trim().split(/\r?\n/).filter(Boolean).map((l) => JSON.parse(l)) : []);
const rows = readJsonl(args.raw);
const events = readJsonl(args.events).map((e) => ({ ...e, ts: Date.parse(e.t) }));
if (!rows.length) throw new Error('log monitor kosong');

const start = Date.parse(rows[0].t);
const rel = (ts) => Math.round((ts - start) / 1000);
const isOk = (r) => r.s >= 200 && r.s < 400;
const short = (id) => (id && id.startsWith('i-') ? `…${id.slice(-5)}` : id);

const total = rows.length;
const ok = rows.filter(isOk).length;
const byStatus = {};
for (const r of rows) {
  const k = r.s === 0 ? `timeout/${r.e || 'err'}` : String(r.s);
  byStatus[k] = (byStatus[k] || 0) + 1;
}

// streak error terpanjang
let longest = { n: 0, from: null, to: null };
let cur = null;
for (const r of rows) {
  if (!isOk(r)) {
    if (!cur) cur = { n: 0, from: r.t };
    cur.n += 1; cur.to = r.t;
    if (cur.n > longest.n) longest = { ...cur };
  } else cur = null;
}
const firstErr = rows.find((r) => !isOk(r));
const lastErr = [...rows].reverse().find((r) => !isOk(r));
const healthRows = rows.filter((r) => r.hs !== undefined);
const healthOk = healthRows.filter((r) => r.hs === 200).length;

const lines = [
  `# ${args.title}`, '',
  `- Target: \`${BASE_URL}\` (endpoint dipantau: \`${args.path || '/api/items?limit=1'}\`, interval ~${args.interval || 500} ms)`,
  `- Periode pantau: ${rows[0].t} s/d ${rows[rows.length - 1].t} (${rel(Date.parse(rows[rows.length - 1].t))} detik)`, '',
];
if (args.intro) lines.push(args.intro.replace(/\\n/g, '\n'), '');

lines.push('## Ringkasan', '', '| Metrik | Nilai |', '|---|---|');
lines.push(`| Total request | ${total} |`);
lines.push(`| Berhasil (2xx/3xx) | ${ok} (${(100 * ok / total).toFixed(2)}%) |`);
lines.push(`| Distribusi status | ${Object.entries(byStatus).map(([k, v]) => `${k}: ${v}`).join(', ')} |`);
lines.push(`| Error beruntun terpanjang | ${longest.n ? `${longest.n} request (${longest.from} → ${longest.to}, ~${Math.round((Date.parse(longest.to) - Date.parse(longest.from)) / 1000) + 1} dtk)` : 'tidak ada'} |`);
lines.push(`| Rentang dampak (error pertama → terakhir) | ${firstErr ? `T+${rel(Date.parse(firstErr.t))}s → T+${rel(Date.parse(lastErr.t))}s` : 'tidak ada error'} |`);
if (healthRows.length) lines.push(`| Liveness \`/health\` OK | ${healthOk}/${healthRows.length} |`);
const instances = [...new Set(rows.map((r) => r.by).filter((b) => b && b !== '-'))];
lines.push(`| Instance yang melayani | ${instances.join(', ')} |`);
lines.push('');

lines.push('## Kronologi kejadian infrastruktur', '', '| Waktu (UTC) | T+ | Kejadian |', '|---|---|---|');
for (const e of events) lines.push(`| ${e.t} | ${rel(e.ts)}s | ${e.msg.replace(/\|/g, '\\|')} |`);
lines.push('');

const bucket = Number(args.bucket || 10);
lines.push(`## Timeline per ${bucket} detik`, '', '| Jendela | Request | OK | Gagal | Status gagal | Instance yang melayani | Kejadian |', '|---|---|---|---|---|---|---|');
const lastRel = rel(Date.parse(rows[rows.length - 1].t));
for (let b = 0; b <= lastRel; b += bucket) {
  const inB = rows.filter((r) => { const x = rel(Date.parse(r.t)); return x >= b && x < b + bucket; });
  if (!inB.length) continue;
  const bad = inB.filter((r) => !isOk(r));
  const codes = [...new Set(bad.map((r) => (r.s === 0 ? 'timeout' : r.s)))].join(',');
  const servers = {};
  for (const r of inB) if (r.by !== '-') servers[short(r.by)] = (servers[short(r.by)] || 0) + 1;
  const evs = events.filter((e) => rel(e.ts) >= b && rel(e.ts) < b + bucket).map((e) => e.msg.replace(/\|/g, '\\|')).join('; ');
  lines.push(`| T+${b}-${b + bucket}s | ${inB.length} | ${inB.length - bad.length} | ${bad.length ? `**${bad.length}**` : 0} | ${codes || '-'} | ${Object.entries(servers).map(([k, v]) => `${k}(${v})`).join(' ')} | ${evs} |`);
}
lines.push('');
if (args.extra && existsSync(args.extra)) lines.push(readFileSync(args.extra, 'utf8').replace(/^﻿/, ''), '');

const outPath = resolve(EVIDENCE_DIR, args.out);
writeFileSync(outPath, lines.join('\n'), 'utf8');
console.log(`Bukti tersimpan: ${outPath}`);
console.log(`Ketersediaan: ${(100 * ok / total).toFixed(2)}% (${ok}/${total}); error beruntun terpanjang: ${longest.n}`);
