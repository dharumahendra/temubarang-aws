// Membangun laporan PDF pengumpulan dari README + bukti pengujian + screenshot.
// Pakai: node tools/report/build.mjs --repo <url> --video <url> --out "<path>.pdf"
import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs';
import { resolve, dirname, join, basename } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { marked } from 'marked';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..', '..');
const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, arr) => {
  if (a.startsWith('--')) acc.push([a.slice(2), arr[i + 1]]);
  return acc;
}, []));
const repoUrl = args.repo || '(tautan repository)';
const videoUrl = args.video || '(tautan video demo)';
const appUrl = args.app || '';
const outPdf = resolve(args.out || join(root, 'report.pdf'));

const read = (p) => readFileSync(join(root, p), 'utf8');
const esc = (s) => s.replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]));

// README tanpa blok mermaid (diagram PNG sudah ada) dan tanpa daftar isi
let readme = read('README.md')
  .replace(/```mermaid[\s\S]*?```/g, 'Pengguna → CloudFront (HTTPS) → ALB (hanya dari CloudFront + header rahasia) → EC2 Auto Scaling di 2 AZ (subnet privat) → RDS MySQL (TLS) dan S3 (foto, via VPC endpoint); EC2 mengambil rahasia dari Secrets Manager / SSM Parameter Store (SecureString) dan mengirim log ke CloudWatch.')
  .replace(/## Daftar isi[\s\S]*?---/, '')
  .replace(/_<!-- VIDEO_URL -->[^_]*_/, `[${videoUrl}](${videoUrl})`)
  .replace(/^# .*$/m, '');

// Bukti: ringkasan + timeline (log request/response lengkap ada di repository)
const evDir = join(root, 'docs', 'evidence');
const evFiles = existsSync(evDir) ? readdirSync(evDir).filter((f) => f.endsWith('.md')).sort() : [];
let evidence = '';
for (const f of evFiles) {
  let md = readFileSync(join(evDir, f), 'utf8');
  const cut = md.indexOf('## Log request / response');
  if (cut > 0) md = `${md.slice(0, cut)}\n> Log request/response lengkap: \`docs/evidence/${f}\` di repository.\n`;
  md = md.replace(/^# /m, '## ').replace(/^## (?!#)(?=.)/gm, (m, off) => (off === 0 ? m : '### '));
  evidence += `<section class="ev"><div class="evfile">docs/evidence/${esc(f)}</div>\n${marked.parse(md)}</section>\n`;
}

// Screenshot konsol (opsional): docs/img/screenshots/*.png
const shotDir = join(root, 'docs', 'img', 'screenshots');
let shots = '';
if (existsSync(shotDir)) {
  for (const f of readdirSync(shotDir).filter((x) => /\.(png|jpe?g)$/i.test(x)).sort()) {
    const caption = basename(f).replace(/^\d+[-_]?/, '').replace(/\.[^.]+$/, '').replace(/[-_]/g, ' ');
    shots += `<figure><img src="${pathToFileURL(join(shotDir, f)).href}"><figcaption>${esc(caption)}</figcaption></figure>\n`;
  }
}

const archImg = pathToFileURL(join(root, 'docs', 'img', 'architecture.png')).href;
const readmeHtml = marked.parse(readme).replace('src="docs/img/architecture.png"', `src="${archImg}"`);
const today = new Date().toLocaleDateString('id-ID', { day: 'numeric', month: 'long', year: 'numeric' });

const html = `<!DOCTYPE html><html lang="id"><head><meta charset="utf-8"><title>535960_Dharu Bintang Mahendratama_CC</title>
<style>
  @page { size: A4; margin: 16mm 14mm; }
  body { font-family: "Segoe UI", Arial, sans-serif; font-size: 10.2pt; color: #1f2933; line-height: 1.45; }
  h1 { font-size: 20pt; margin: 0 0 6px; } h2 { font-size: 14pt; border-bottom: 2px solid #0f766e; padding-bottom: 3px; margin-top: 22px; page-break-after: avoid; }
  h3 { font-size: 11.5pt; margin: 14px 0 6px; page-break-after: avoid; }
  table { border-collapse: collapse; width: 100%; margin: 8px 0; font-size: 8.6pt; page-break-inside: auto; }
  th, td { border: 1px solid #cfd6dd; padding: 3px 5px; vertical-align: top; text-align: left; word-break: break-word; }
  th { background: #eef2f5; } tr { page-break-inside: avoid; }
  code { font-family: Consolas, monospace; font-size: 8.6pt; background: #f2f4f6; padding: 0 3px; border-radius: 3px; }
  pre { background: #f6f8fa; border: 1px solid #e1e4e8; padding: 8px; font-size: 8pt; white-space: pre-wrap; word-break: break-all; page-break-inside: avoid; }
  pre code { background: none; padding: 0; }
  img { max-width: 100%; }
  blockquote { margin: 6px 0; padding: 4px 10px; border-left: 3px solid #94a3b8; color: #475569; }
  .cover { height: 250mm; display: flex; flex-direction: column; justify-content: center; page-break-after: always; }
  .cover .kicker { color: #0f766e; font-weight: 700; letter-spacing: 1px; font-size: 11pt; }
  .cover h1 { font-size: 26pt; } .cover .sub { font-size: 13pt; color: #475569; margin-bottom: 28px; }
  .cover table { width: auto; font-size: 11pt; } .cover td { border: none; padding: 4px 14px 4px 0; }
  .cover .links td:first-child { font-weight: 700; }
  .ev { page-break-before: always; } .evfile { font-family: Consolas, monospace; color: #64748b; font-size: 8.5pt; }
  figure { margin: 10px 0 16px; page-break-inside: avoid; } figure img { border: 1px solid #cbd5e1; }
  figcaption { font-size: 8.5pt; color: #475569; text-align: center; margin-top: 4px; }
  .section-break { page-break-before: always; }
</style></head><body>
<div class="cover">
  <div class="kicker">TUGAS AKHIR CLOUD COMPUTING · PAKET PENGUMPULAN</div>
  <h1>TemuBarang: Lost &amp; Found Kampus di AWS</h1>
  <div class="sub">Arsitektur 3-tier high availability: CloudFront · ALB · EC2 Auto Scaling · RDS MySQL · S3 · SSM Parameter Store / Secrets Manager · CloudWatch</div>
  <table>
    <tr><td>Nama</td><td><b>Dharu Bintang Mahendratama</b></td></tr>
    <tr><td>NIU</td><td><b>535960</b></td></tr>
    <tr><td>Platform</td><td>AWS Academy Cloud Foundations Sandbox (us-east-1)</td></tr>
    <tr><td>Tanggal</td><td>${today}</td></tr>
  </table>
  <br>
  <table class="links">
    <tr><td>Git repository</td><td><a href="${esc(repoUrl)}">${esc(repoUrl)}</a></td></tr>
    <tr><td>Video demo</td><td><a href="${esc(videoUrl)}">${esc(videoUrl)}</a></td></tr>
    ${appUrl ? `<tr><td>URL aplikasi (saat pengujian)</td><td>${esc(appUrl)}</td></tr>` : ''}
  </table>
  <p style="margin-top:30px;color:#64748b;font-size:9pt">Isi dokumen: (1) README + arsitektur as-built, (2) bukti pengujian (fungsional, persistensi,
  keamanan, kegagalan/pemulihan), (3) screenshot AWS Console. Semua kredensial telah dihapus/disamarkan, dan seluruh resource AWS
  dihapus setelah pengujian dan rekaman video (lihat bagian Cleanup).</p>
</div>
<h1>1. README &amp; Arsitektur</h1>
${readmeHtml}
${shots ? `<h1 class="section-break">2. Screenshot AWS Console &amp; aplikasi</h1>${shots}` : ''}
<h1 class="section-break">${shots ? '3' : '2'}. Bukti Pengujian</h1>
<p>Bukti berikut dihasilkan otomatis oleh <code>scripts/run-all-tests.ps1</code> terhadap deployment nyata di AWS Academy Sandbox (dijalankan dari EC2 deployer, lihat <code>05-deployment-log.md</code>).</p>
${evidence}
</body></html>`;

const htmlPath = join(here, 'report.html');
writeFileSync(htmlPath, html, 'utf8');

const chromes = [
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
  'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe',
  '/usr/bin/google-chrome', '/usr/bin/chromium',
];
const browser = chromes.find((c) => existsSync(c));
if (!browser) throw new Error('Chrome/Edge tidak ditemukan untuk print-to-pdf');
execFileSync(browser, [
  '--headless=new', '--disable-gpu', '--no-first-run', '--no-pdf-header-footer',
  `--user-data-dir=${join(here, '.chrome-profile')}`,
  `--print-to-pdf=${outPdf}`, pathToFileURL(htmlPath).href,
], { stdio: 'ignore' });
console.log(`PDF: ${outPdf}`);
