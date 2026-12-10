# Uji Kegagalan D - Database tidak tersedia (RDS reboot)

- Target: `https://d3b03vz2t1i0qe.cloudfront.net` (endpoint dipantau: `/api/items?limit=1`, interval ~500 ms)
- Periode pantau: 2026-12-10T11:01:00.722Z s/d 2026-12-10T11:02:32.776Z (92 detik)

**Skenario:** instance RDS di-reboot saat aplikasi melayani trafik (database tidak tersedia sementara).

**Harapan:** API mengembalikan **503 + Retry-After** yang terkendali (bukan hang/crash); endpoint liveness /health tetap 200 sehingga ALB/ASG **tidak** mengganti instance yang sebenarnya sehat (mencegah cascading failure); koneksi pulih otomatis lewat connection pool begitu RDS kembali, dan data tetap utuh.

## Ringkasan

| Metrik | Nilai |
|---|---|
| Total request | 185 |
| Berhasil (2xx/3xx) | 164 (88.65%) |
| Distribusi status | 200: 164, 503: 21 |
| Error beruntun terpanjang | 21 request (2026-12-10T11:01:21.245Z → 2026-12-10T11:01:31.248Z, ~11 dtk) |
| Rentang dampak (error pertama → terakhir) | T+21s → T+31s |
| Liveness `/health` OK | 185/185 |
| Instance yang melayani | i-0855856cd0fdccb62, i-040a79d03b2cd326d |

## Kronologi kejadian infrastruktur

| Waktu (UTC) | T+ | Kejadian |
|---|---|---|
| 2026-12-10T11:01:15.567Z | 15s | KEGAGALAN: reboot RDS temubarang-database-bldlei4r9igp (database tidak tersedia sementara) |
| 2026-12-10T11:01:16.996Z | 16s | Status RDS: rebooting |
| 2026-12-10T11:02:02.652Z | 62s | Status RDS: available |
| 2026-12-10T11:02:33.218Z | 92s | Target ALB setelah kejadian: i-0855856cd0fdccb62=healthy, i-040a79d03b2cd326d=healthy |

## Timeline per 10 detik

| Jendela | Request | OK | Gagal | Status gagal | Instance yang melayani | Kejadian |
|---|---|---|---|---|---|---|
| T+0-10s | 19 | 19 | 0 | - | …ccb62(8) …d326d(11) | |
| T+10-20s | 20 | 20 | 0 | - | …ccb62(10) …d326d(10) | KEGAGALAN: reboot RDS temubarang-database-bldlei4r9igp (database tidak tersedia sementara); Status RDS: rebooting |
| T+20-30s | 20 | 2 | **18** | 503 | …ccb62(12) …d326d(8) | |
| T+30-40s | 20 | 17 | **3** | 503 | …ccb62(11) …d326d(9) | |
| T+40-50s | 20 | 20 | 0 | - | …ccb62(10) …d326d(10) | |
| T+50-60s | 20 | 20 | 0 | - | …ccb62(8) …d326d(12) | |
| T+60-70s | 20 | 20 | 0 | - | …ccb62(11) …d326d(9) | Status RDS: available |
| T+70-80s | 20 | 20 | 0 | - | …ccb62(11) …d326d(9) | |
| T+80-90s | 20 | 20 | 0 | - | …d326d(12) …ccb62(8) | |
| T+90-100s | 6 | 6 | 0 | - | …d326d(4) …ccb62(2) | Target ALB setelah kejadian: i-0855856cd0fdccb62=healthy, i-040a79d03b2cd326d=healthy |

Kedua instance tetap sama sebelum dan sesudah kejadian (tidak ada penggantian instance yang tidak perlu), dan semua
error berupa **503 terkendali** (bukan 502/timeout). Verifikasi data sesudahnya: `02-persistence-3-after-rds-reboot.md` (7/7 PASS).
