# Uji Kegagalan A - Instance EC2 mati mendadak

- Target: `https://d3b03vz2t1i0qe.cloudfront.net` (endpoint dipantau: `/api/items?limit=1`, interval ~500 ms)
- Periode pantau: 2026-12-10T10:10:48.639Z s/d 2026-12-10T10:13:11.224Z (143 detik)

**Skenario:** satu dari dua instance EC2 di-terminate paksa saat aplikasi melayani trafik.

**Harapan:** ALB berhenti mengirim trafik ke instance yang mati, instance lain tetap melayani; Auto Scaling Group mendeteksi kapasitas kurang dan meluncurkan instance pengganti secara otomatis (self-healing).

**Waktu pemulihan kapasitas penuh:** 106 detik sejak instance dimatikan.

## Ringkasan

| Metrik | Nilai |
|---|---|
| Total request | 259 |
| Berhasil (2xx/3xx) | 250 (96.53%) |
| Distribusi status | 200: 250, 502: 6, timeout/TimeoutError: 3 |
| Error beruntun terpanjang | 2 request (2026-12-10T10:11:13.658Z → 2026-12-10T10:11:14.159Z, ~2 dtk) |
| Rentang dampak (error pertama → terakhir) | T+25s → T+42s |
| Instance yang melayani | i-0a7b5b379ae3dfa49, i-0b6fb7025fc2b58d3, i-002ae0312614a9668 |

## Kronologi kejadian infrastruktur

| Waktu (UTC) | T+ | Kejadian |
|---|---|---|
| 2026-12-10T10:10:49.139Z | 1s | Baseline: target healthy = i-0b6fb7025fc2b58d3, i-0a7b5b379ae3dfa49 |
| 2026-12-10T10:11:09.144Z | 21s | KEGAGALAN: terminate paksa i-0b6fb7025fc2b58d3 (InService/Healthy us-east-1b) via EC2 API (mensimulasikan server mati) |
| 2026-12-10T10:11:11.507Z | 23s | Target ALB i-0b6fb7025fc2b58d3 -> healthy |
| 2026-12-10T10:11:11.508Z | 23s | Target ALB i-0a7b5b379ae3dfa49 -> healthy |
| 2026-12-10T10:11:11.508Z | 23s | ASG instance i-0a7b5b379ae3dfa49 -> InService/Healthy us-east-1a |
| 2026-12-10T10:11:11.509Z | 23s | ASG instance i-0b6fb7025fc2b58d3 -> InService/Healthy us-east-1b |
| 2026-12-10T10:11:36.208Z | 48s | Target ALB i-0b6fb7025fc2b58d3 -> draining |
| 2026-12-10T10:11:36.209Z | 48s | ASG instance i-0b6fb7025fc2b58d3 -> Terminating/Unhealthy us-east-1b |
| 2026-12-10T10:11:36.210Z | 48s | ASG instance i-002ae0312614a9668 -> Pending/Healthy us-east-1b |
| 2026-12-10T10:11:42.393Z | 54s | Target ALB i-002ae0312614a9668 -> initial |
| 2026-12-10T10:11:42.394Z | 54s | ASG instance i-002ae0312614a9668 -> InService/Healthy us-east-1b |
| 2026-12-10T10:11:54.818Z | 66s | Target ALB i-002ae0312614a9668 -> unhealthy |
| 2026-12-10T10:12:07.080Z | 78s | Target ALB i-0b6fb7025fc2b58d3 -> dikeluarkan dari target group |
| 2026-12-10T10:12:07.080Z | 78s | ASG instance i-0b6fb7025fc2b58d3 -> keluar dari grup |
| 2026-12-10T10:12:56.419Z | 128s | Target ALB i-002ae0312614a9668 -> healthy |
| 2026-12-10T10:12:56.421Z | 128s | PULIH: 2 target healthy (waktu sejak mulai pantau: 106 dtk) |

## Timeline per 10 detik

| Jendela | Request | OK | Gagal | Status gagal | Instance yang melayani | Kejadian |
|---|---|---|---|---|---|---|
| T+0-10s | 19 | 19 | 0 | - | …dfa49(9) …b58d3(10) | Baseline: target healthy = i-0b6fb7025fc2b58d3, i-0a7b5b379ae3dfa49 |
| T+10-20s | 20 | 20 | 0 | - | …dfa49(11) …b58d3(9) | |
| T+20-30s | 20 | 15 | **5** | 502 | …b58d3(5) …dfa49(10) | KEGAGALAN: terminate paksa i-0b6fb7025fc2b58d3 (InService/Healthy us-east-1b) via EC2 API (mensimulasikan server mati); Target ALB i-0b6fb7025fc2b58d3 -> healthy; Target ALB i-0a7b5b379ae3dfa49 -> healthy; ASG instance i-0a7b5b379ae3dfa49 -> InService/Healthy us-east-1a; ASG instance i-0b6fb7025fc2b58d3 -> InService/Healthy us-east-1b |
| T+30-40s | 5 | 2 | **3** | 502,timeout | …dfa49(2) | |
| T+40-50s | 8 | 7 | **1** | timeout | …dfa49(7) | Target ALB i-0b6fb7025fc2b58d3 -> draining; ASG instance i-0b6fb7025fc2b58d3 -> Terminating/Unhealthy us-east-1b; ASG instance i-002ae0312614a9668 -> Pending/Healthy us-east-1b |
| T+50-60s | 20 | 20 | 0 | - | …dfa49(20) | Target ALB i-002ae0312614a9668 -> initial; ASG instance i-002ae0312614a9668 -> InService/Healthy us-east-1b |
| T+60-70s | 20 | 20 | 0 | - | …dfa49(20) | Target ALB i-002ae0312614a9668 -> unhealthy |
| T+70-80s | 20 | 20 | 0 | - | …dfa49(20) | Target ALB i-0b6fb7025fc2b58d3 -> dikeluarkan dari target group; ASG instance i-0b6fb7025fc2b58d3 -> keluar dari grup |
| T+80-90s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+90-100s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+100-110s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+110-120s | 20 | 20 | 0 | - | …dfa49(20) | |
| T+120-130s | 20 | 20 | 0 | - | …dfa49(15) …a9668(5) | Target ALB i-002ae0312614a9668 -> healthy; PULIH: 2 target healthy (waktu sejak mulai pantau: 106 dtk) |
| T+130-140s | 20 | 20 | 0 | - | …dfa49(11) …a9668(9) | |
| T+140-150s | 7 | 7 | 0 | - | …dfa49(3) …a9668(4) | |

## Aktivitas Auto Scaling (describe-scaling-activities)

| Mulai | Selesai | Status | Deskripsi | Penyebab |
|---|---|---|---|---|
| 12/10/2026 10:11:33 | 12/10/2026 10:11:41 | Successful | Launching a new EC2 instance: i-002ae0312614a9668 | At 2026-12-10T10:11:32Z an instance was launched in response to an unhealthy instance needing to be replaced.... |
| 12/10/2026 10:11:31 | 12/10/2026 10:12:04 | Successful | Terminating EC2 instance: i-0b6fb7025fc2b58d3 | At 2026-12-10T10:11:31Z an instance was taken out of service in response to an EC2 health check indicating it has been terminated or stopped.... |
| 12/10/2026 10:07:35 | 12/10/2026 10:07:41 | Successful | Launching a new EC2 instance: i-0b6fb7025fc2b58d3 | At 2026-12-10T10:07:30Z a user request update of AutoScalingGroup constraints to min: 2, max: 4, desired: 2 changing the desired capacity from 0 to 2. At 2026-12-10T10:07:33Z an instance was started in response to a dif... |
| 12/10/2026 10:07:35 | 12/10/2026 10:07:41 | Successful | Launching a new EC2 instance: i-0a7b5b379ae3dfa49 | At 2026-12-10T10:07:30Z a user request update of AutoScalingGroup constraints to min: 2, max: 4, desired: 2 changing the desired capacity from 0 to 2. At 2026-12-10T10:07:33Z an instance was started in response to a dif... |
