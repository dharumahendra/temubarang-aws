# Uji Persistensi - Verifikasi setelah RDS reboot

- Waktu uji: 2026-12-10T11:02:33.629Z (UTC)
- Target: `https://d3b03vz2t1i0qe.cloudfront.net`
- Hasil: **7/7 PASS**

Memastikan data penanda `P-MXHFYYMG` (dibuat 2026-12-10T10:56:18.391Z) masih utuh setelah RDS reboot.

| # | Skenario | Hasil | Status HTTP | Waktu | Keterangan |
|---|---|---|---|---|---|| 1 | Laporan #8 masih ada & semua field identik | PASS | 200 | 155 ms | dicatat awal oleh i-002ae0312614a9668, kini dilayani i-0855856cd0fdccb62 |
| 2 | Foto laporan #8 di S3 masih utuh (sha256 sama) | PASS | 200 | 59 ms | sha256=2a5a6052e599b9d0... |
| 3 | Laporan #9 masih ada & semua field identik | PASS | 200 | 11 ms | dicatat awal oleh i-0a7b5b379ae3dfa49, kini dilayani i-0855856cd0fdccb62 |
| 4 | Foto laporan #9 di S3 masih utuh (sha256 sama) | PASS | 200 | 90 ms | sha256=d34855ebd5b53d4d... |
| 5 | Laporan #10 masih ada & semua field identik | PASS | 200 | 10 ms | dicatat awal oleh i-002ae0312614a9668, kini dilayani i-0855856cd0fdccb62 |
| 6 | Foto laporan #10 di S3 masih utuh (sha256 sama) | PASS | 200 | 29 ms | sha256=c36078669e592a01... |
| 7 | Pencarian penanda mengembalikan ketiga laporan | PASS | 200 | 18 ms | total=3 |

## Catatan

- Instance yang melayani verifikasi: i-0855856cd0fdccb62

## Log request / response

> Skrip uji juga mencatat header dan body setiap request (respons JSON lengkap, header keamanan, dan
> header CloudFront). Bagian log tersebut tidak disalin ke repo agar ringkas; tabel di atas adalah
> keluaran asli skrip yang sama. Jalankan ulang skrip untuk menghasilkan log lengkap.