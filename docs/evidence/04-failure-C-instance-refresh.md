# Uji C - Seluruh instance EC2 diganti (stateless app tier)

- Target: `https://d3b03vz2t1i0qe.cloudfront.net` (endpoint dipantau: `/api/items?limit=1`, interval ~500 ms)
- Periode pantau: 2026-12-10T10:56:19.328Z s/d 2026-12-10T11:00:58.990Z (280 detik)

**Skenario:** seluruh instance EC2 diganti dengan instance baru (rolling replacement manual; instance refresh MinHealthy 100% / MaxHealthy 150%, atau bila API itu diblokir SCP lab: terminate satu per satu dan menunggu pengganti sehat).

**Harapan:** tidak ada data yang hilang karena state disimpan di RDS dan S3 (bukan disk EC2), dan pengguna tetap terlayani selama penggantian (rolling).

> Catatan: di AWS Academy Sandbox, `autoscaling:StartInstanceRefresh` ditolak oleh *service control policy*
> organisasi lab (explicit deny). Karena itu skrip memakai rolling replacement manual. Verifikasi
> persistensi sesudahnya ada di `02-persistence-2-after-instance-refresh.md` (7/7 PASS).

## Ringkasan

| Metrik | Nilai |
|---|---|
| Total request | 497 |
| Berhasil (2xx/3xx) | 477 (95.98%) |
| Distribusi status | 200: 477, 502: 13, timeout/TimeoutError: 7 |
| Error beruntun terpanjang | 3 request (2026-12-10T10:58:46.422Z → 2026-12-10T10:58:47.423Z, ~2 dtk) |
| Rentang dampak (error pertama → terakhir) | T+14s → T+163s |
| Instance yang melayani | i-002ae0312614a9668, i-0a7b5b379ae3dfa49, i-0855856cd0fdccb62, i-040a79d03b2cd326d |

## Kronologi kejadian infrastruktur

| Waktu (UTC) | T+ | Kejadian |
|---|---|---|
| 2026-12-10T10:56:19.164Z | 0s | Instance sebelum refresh: i-002ae0312614a9668, i-0a7b5b379ae3dfa49 |
| 2026-12-10T10:56:29.868Z | 11s | StartInstanceRefresh ditolak oleh SCP lab -> rolling replacement manual (satu per satu, tunggu 2 target healthy sebelum lanjut) |
| 2026-12-10T10:56:30.476Z | 11s | Ganti instance lama i-002ae0312614a9668 (terminate; ASG meluncurkan pengganti) |
| 2026-12-10T10:56:32.807Z | 13s | Target ALB i-002ae0312614a9668 -> healthy |
| 2026-12-10T10:56:32.808Z | 13s | Target ALB i-0a7b5b379ae3dfa49 -> healthy |
| 2026-12-10T10:56:32.809Z | 13s | ASG instance i-002ae0312614a9668 -> InService/Healthy us-east-1b |
| 2026-12-10T10:56:32.809Z | 13s | ASG instance i-0a7b5b379ae3dfa49 -> InService/Healthy us-east-1a |
| 2026-12-10T10:56:57.424Z | 38s | Target ALB i-002ae0312614a9668 -> dikeluarkan dari target group |
| 2026-12-10T10:57:22.041Z | 63s | ASG instance i-002ae0312614a9668 -> InService/Unhealthy us-east-1b |
| 2026-12-10T10:57:28.163Z | 69s | ASG instance i-002ae0312614a9668 -> Terminating/Unhealthy us-east-1b |
| 2026-12-10T10:57:28.163Z | 69s | ASG instance i-0855856cd0fdccb62 -> Pending/Healthy us-east-1b |
| 2026-12-10T10:57:34.316Z | 75s | Target ALB i-0855856cd0fdccb62 -> initial |
| 2026-12-10T10:57:34.317Z | 75s | ASG instance i-0855856cd0fdccb62 -> InService/Healthy us-east-1b |
| 2026-12-10T10:57:46.648Z | 87s | Target ALB i-0855856cd0fdccb62 -> unhealthy |
| 2026-12-10T10:57:58.920Z | 100s | ASG instance i-002ae0312614a9668 -> keluar dari grup |
| 2026-12-10T10:58:41.928Z | 143s | Target ALB i-0855856cd0fdccb62 -> healthy |
| 2026-12-10T10:58:41.932Z | 143s | PULIH: 2 target healthy (waktu sejak mulai pantau: 130 dtk) |
| 2026-12-10T10:58:41.932Z | 143s | Ganti instance lama i-0a7b5b379ae3dfa49 (terminate; ASG meluncurkan pengganti) |
| 2026-12-10T10:58:44.165Z | 145s | Target ALB i-0a7b5b379ae3dfa49 -> healthy |
| 2026-12-10T10:58:44.166Z | 145s | Target ALB i-0855856cd0fdccb62 -> healthy |
| 2026-12-10T10:58:44.167Z | 145s | ASG instance i-0a7b5b379ae3dfa49 -> InService/Healthy us-east-1a |
| 2026-12-10T10:58:44.167Z | 145s | ASG instance i-0855856cd0fdccb62 -> InService/Healthy us-east-1b |
| 2026-12-10T10:59:08.953Z | 170s | Target ALB i-0a7b5b379ae3dfa49 -> unhealthy |
| 2026-12-10T10:59:15.070Z | 176s | Target ALB i-0a7b5b379ae3dfa49 -> dikeluarkan dari target group |
| 2026-12-10T10:59:21.197Z | 182s | ASG instance i-0a7b5b379ae3dfa49 -> InService/Unhealthy us-east-1a |
| 2026-12-10T10:59:33.506Z | 194s | ASG instance i-0a7b5b379ae3dfa49 -> Terminating/Unhealthy us-east-1a |
| 2026-12-10T10:59:33.507Z | 194s | ASG instance i-040a79d03b2cd326d -> Pending/Healthy us-east-1a |
| 2026-12-10T10:59:39.687Z | 200s | Target ALB i-040a79d03b2cd326d -> initial |
| 2026-12-10T10:59:39.687Z | 200s | ASG instance i-040a79d03b2cd326d -> InService/Healthy us-east-1a |
| 2026-12-10T10:59:52.030Z | 213s | Target ALB i-040a79d03b2cd326d -> unhealthy |
| 2026-12-10T11:00:22.888Z | 244s | ASG instance i-0a7b5b379ae3dfa49 -> keluar dari grup |
| 2026-12-10T11:00:47.589Z | 268s | Target ALB i-040a79d03b2cd326d -> healthy |
| 2026-12-10T11:00:47.590Z | 268s | PULIH: 2 target healthy (waktu sejak mulai pantau: 125 dtk) |
| 2026-12-10T11:00:48.746Z | 269s | Target ALB i-0855856cd0fdccb62 -> healthy |
| 2026-12-10T11:00:48.747Z | 269s | Target ALB i-040a79d03b2cd326d -> healthy |
| 2026-12-10T11:00:48.747Z | 269s | ASG instance i-0855856cd0fdccb62 -> InService/Healthy us-east-1b |
| 2026-12-10T11:00:48.747Z | 269s | ASG instance i-040a79d03b2cd326d -> InService/Healthy us-east-1a |
| 2026-12-10T11:00:48.748Z | 269s | PULIH: 2 target healthy (waktu sejak mulai pantau: 1 dtk) |
| 2026-12-10T11:00:49.385Z | 270s | Instance sesudah refresh: i-0855856cd0fdccb62, i-040a79d03b2cd326d |

## Timeline per 10 detik

| Jendela | Request | OK | Gagal | Status gagal | Instance yang melayani | Kejadian |
|---|---|---|---|---|---|---|
| T+0-10s | 19 | 19 | 0 | - | …a9668(9) …dfa49(10) | Instance sebelum refresh: i-002ae0312614a9668, i-0a7b5b379ae3dfa49 |
| T+10-20s | 20 | 14 | **6** | 502 | …a9668(4) …dfa49(10) | StartInstanceRefresh ditolak oleh SCP lab -> rolling replacement manual; Ganti instance lama i-002ae0312614a9668 |
| T+20-30s | 4 | 2 | **2** | timeout | …dfa49(2) | |
| T+30-40s | 4 | 2 | **2** | timeout | …dfa49(2) | Target ALB i-002ae0312614a9668 -> dikeluarkan dari target group |
| T+40-50s | 16 | 16 | 0 | - | …dfa49(16) | |
| T+50-60s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+60-70s | 20 | 20 | 0 | - | …dfa49(20) | ASG: i-002ae0312614a9668 Terminating; i-0855856cd0fdccb62 Pending |
| T+70-80s | 20 | 20 | 0 | - | …dfa49(20) | Target ALB i-0855856cd0fdccb62 -> initial |
| T+80-90s | 20 | 20 | 0 | - | …dfa49(20) | Target ALB i-0855856cd0fdccb62 -> unhealthy |
| T+90-100s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+100-110s | 20 | 20 | 0 | - | …dfa49(20) | ASG instance i-002ae0312614a9668 -> keluar dari grup |
| T+110-120s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+120-130s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+130-140s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+140-150s | 20 | 15 | **5** | 502 | …dfa49(8) …ccb62(7) | PULIH (130 dtk); Ganti instance lama i-0a7b5b379ae3dfa49 |
| T+150-160s | 6 | 2 | **4** | 502,timeout | …ccb62(2) | |
| T+160-170s | 7 | 6 | **1** | timeout | …ccb62(6) | |
| T+170-180s | 20 | 20 | 0 | - | …ccb62(20) | Target ALB i-0a7b5b379ae3dfa49 -> unhealthy, dikeluarkan dari target group |
| T+180-190s | 20 | 20 | 0 | - | …ccb62(20) | |
| T+190-200s | 20 | 20 | 0 | - | …ccb62(20) | ASG: i-0a7b5b379ae3dfa49 Terminating; i-040a79d03b2cd326d Pending |
| T+200-210s | 20 | 20 | 0 | - | …ccb62(20) | Target ALB i-040a79d03b2cd326d -> initial |
| T+210-220s | 20 | 20 | 0 | - | …ccb62(20) | Target ALB i-040a79d03b2cd326d -> unhealthy |
| T+220-230s | 20 | 20 | 0 | - | …ccb62(20) | |
| T+230-240s | 20 | 20 | 0 | - | …ccb62(20) | |
| T+240-250s | 20 | 20 | 0 | - | …ccb62(20) | ASG instance i-0a7b5b379ae3dfa49 -> keluar dari grup |
| T+250-260s | 20 | 20 | 0 | - | …ccb62(20) | |
| T+260-270s | 20 | 20 | 0 | - | …ccb62(19) …d326d(1) | PULIH: 2 target healthy (125 dtk) |
| T+270-280s | 20 | 20 | 0 | - | …d326d(11) …ccb62(9) | Instance sesudah refresh: i-0855856cd0fdccb62, i-040a79d03b2cd326d |
| T+280-290s | 1 | 1 | 0 | - | …ccb62(1) | |

> Kolom "Kejadian" pada tabel per 10 detik diringkas; kejadian lengkap ada di tabel kronologi di atas.
