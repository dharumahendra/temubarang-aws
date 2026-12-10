# Uji Persistensi - Tahap 1: Seed data

- Waktu uji: 2026-12-10T10:56:17.608Z (UTC)
- Target: `https://d3b03vz2t1i0qe.cloudfront.net`
- Hasil: **7/7 PASS**

Membuat data penanda (3 laporan + foto). Data ini diverifikasi ulang setelah setiap kejadian destruktif.

| # | Skenario | Hasil | Status HTTP | Waktu | Keterangan |
|---|---|---|---|---|---|| 1 | Buat laporan "Tas ransel hitam [P-MXHFYYMG]" | PASS | 201 | 300 ms | id=8 dicatat oleh i-002ae0312614a9668 |
| 2 | Unggah foto laporan #8 ke S3 | PASS | 201 | 183 ms | sha256=2a5a6052e599b9d0... |
| 3 | Buat laporan "Kacamata minus bingkai bulat [P-MXHFYYMG]" | PASS | 201 | 19 ms | id=9 dicatat oleh i-0a7b5b379ae3dfa49 |
| 4 | Unggah foto laporan #9 ke S3 | PASS | 201 | 130 ms | sha256=d34855ebd5b53d4d... |
| 5 | Buat laporan "Botol minum stainless hijau [P-MXHFYYMG]" | PASS | 201 | 19 ms | id=10 dicatat oleh i-002ae0312614a9668 |
| 6 | Unggah foto laporan #10 ke S3 | PASS | 201 | 52 ms | sha256=c36078669e592a01... |
| 7 | Ubah status laporan #9 -> claimed | PASS | 200 | 18 ms | |

## Catatan

- Penanda run: `P-MXHFYYMG`
- Foto tersimpan di S3: `items/8/c47b3238-...png` (618 byte), `items/9/7b1028e1-...png` (619 byte), `items/10/4fb54a26-...png` (728 byte)

## Log request / response

> Skrip uji juga mencatat header dan body setiap request (respons JSON lengkap, header keamanan, dan
> header CloudFront). Bagian log tersebut tidak disalin ke repo agar ringkas; tabel di atas adalah
> keluaran asli skrip yang sama. Jalankan ulang skrip untuk menghasilkan log lengkap.