# Bukti Uji Keamanan (Aplikasi & Edge)

- Waktu uji: 2026-12-10T10:09:08.961Z (UTC)
- Target: `https://d3b03vz2t1i0qe.cloudfront.net`
- Hasil: **23/23 PASS**

Menguji kontrol keamanan yang terlihat dari sisi klien. Kontrol level infrastruktur ada di `03-security-infra.md`.

| # | Skenario | Hasil | Status HTTP | Waktu | Keterangan |
|---|---|---|---|---|---|
| 1 | POST tanpa API key ditolak | PASS | 401 | 153 ms | API key diperlukan (header x-api-key) |
| 2 | POST dengan API key salah ditolak | PASS | 403 | 36 ms | API key tidak valid |
| 3 | DELETE tanpa API key ditolak | PASS | 401 | 12 ms | |
| 4 | PATCH dengan API key salah ditolak | PASS | 403 | 11 ms | |
| 5 | Mass assignment (field id/createdBy/photoKey) ditolak | PASS | 400 | 11 ms | field tidak dikenal: id; field tidak dikenal: createdBy; field tidak dikenal: photoKey |
| 6 | Payload tidak valid -> 400 + detail error | PASS | 400 | 15 ms | title harus 3-120 karakter; location wajib diisi; contact wajib diisi; type harus salah satu dari: lost, found |
| 7 | JSON rusak -> 400 | PASS | 400 | 12 ms | JSON tidak valid |
| 8 | Body > 10 KB -> 413 | PASS | 413 | 12 ms | payload terlalu besar (maksimal 10 KB) |
| 9 | SQLi pada path id (1 OR 1=1) -> 400 | PASS | 400 | 9 ms | id harus bilangan bulat positif |
| 10 | Payload SQLi disimpan sebagai teks biasa (parameterized query) | PASS | 201 | 17 ms | id=3 |
| 11 | Tabel tetap utuh setelah payload DROP TABLE | PASS | 200 | 10 ms | total=2 |
| 12 | SQLi pada pencarian (q=zzz' OR '1'='1' --) tidak membocorkan data | PASS | 200 | 11 ms | total=0 |
| 13 | Payload XSS disimpan apa adanya sebagai data JSON (bukan HTML) | PASS | 201 | 18 ms | id=4 |
| 14 | CSP membatasi script hanya dari origin sendiri (script-src 'self') | PASS | 200 | 17 ms | |
| 15 | File HTML yang menyamar sebagai .png ditolak (cek magic bytes) | PASS | 415 | 14 ms | hanya menerima gambar JPEG, PNG, atau WEBP |
| 16 | Foto > 2 MB ditolak | PASS | 413 | 29 ms | ukuran foto maksimal 2048 KB |
| 17 | Upload foto tanpa API key ditolak | PASS | 401 | 8 ms | |
| 18 | Header keamanan: nosniff, X-Frame-Options, HSTS, tanpa X-Powered-By | PASS | 200 | 9 ms | x-frame-options=SAMEORIGIN |
| 19 | Respons API tidak di-cache (Cache-Control: no-store) | PASS | 200 | 9 ms | no-store |
| 20 | HTTP dialihkan ke HTTPS oleh CloudFront | PASS | 301 | 7 ms | location=https://d3b03vz2t1i0qe.cloudfront.net/health |
| 21 | Akses langsung ke ALB (melewati CloudFront) diblokir | PASS | TimeoutError | 8002 ms | koneksi gagal: TimeoutError (security group hanya menerima prefix list CloudFront) |
| 22 | Akses ALB dengan header X-Origin-Verify palsu tetap diblokir | PASS | TimeoutError | 8001 ms | koneksi gagal: TimeoutError |
| 23 | Rate limiting operasi tulis: 100 request beruntun -> sebagian 429 | PASS | 429 | 13 ms | 401=42, 429=58, lainnya=0 |

## Catatan

- Rate limit dihitung per instance (memory store). Dengan 2 instance di belakang ALB, kuota efektif menjadi ~2x. Untuk produksi, store terpusat (mis. ElastiCache) atau AWS WAF rate-based rule lebih tepat.
- Header keamanan yang teramati di setiap respons (lihat `01-functional.md`): `strict-transport-security: max-age=31536000; includeSubDomains`, `content-security-policy: default-src 'self'; ... script-src 'self'; frame-ancestors 'none'`, `x-content-type-options: nosniff`, `x-frame-options: SAMEORIGIN`.

## Log request / response

> Skrip uji juga mencatat header dan body setiap request. Bagian log tersebut tidak disalin ke repo
> agar ringkas; tabel di atas adalah keluaran asli skrip yang sama (`tests/e2e/security.mjs`).
