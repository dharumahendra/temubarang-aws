# Uji Kegagalan B - Proses aplikasi crash (kill -9)

- Target: `https://d3b03vz2t1i0qe.cloudfront.net` (endpoint dipantau: `/api/items?limit=1`, interval ~500 ms)
- Periode pantau: 2026-12-10T10:13:13.277Z s/d 2026-12-10T10:14:05.310Z (52 detik)

**Skenario:** proses Node.js di salah satu instance dimatikan paksa (SIGKILL) untuk mensimulasikan crash aplikasi.

**Harapan:** unit systemd (Restart=always, RestartSec=3) menyalakan ulang proses dalam hitungan detik tanpa campur tangan manusia; NRestarts bertambah.

## Ringkasan

| Metrik | Nilai |
|---|---|
| Total request | 105 |
| Berhasil (2xx/3xx) | 102 (97.14%) |
| Distribusi status | 200: 102, 502: 3 |
| Error beruntun terpanjang | 1 request (2026-12-10T10:13:29.793Z → 2026-12-10T10:13:29.793Z, ~1 dtk) |
| Rentang dampak (error pertama → terakhir) | T+17s → T+19s |
| Instance yang melayani | i-0a7b5b379ae3dfa49, i-002ae0312614a9668 |

## Kronologi kejadian infrastruktur

| Waktu (UTC) | T+ | Kejadian |
|---|---|---|
| 2026-12-10T10:13:28.118Z | 15s | KEGAGALAN: kill -9 proses Node.js di i-002ae0312614a9668 via SSM Run Command |
| 2026-12-10T10:13:40.038Z | 27s | SSM selesai (Success); systemd me-restart service secara otomatis |
| 2026-12-10T10:14:05.603Z | 52s | Status target ALB: i-002ae0312614a9668=healthy, i-0a7b5b379ae3dfa49=healthy |

## Timeline per 10 detik

| Jendela | Request | OK | Gagal | Status gagal | Instance yang melayani | Kejadian |
|---|---|---|---|---|---|---|
| T+0-10s | 19 | 19 | 0 | - | …dfa49(10) …a9668(9) | |
| T+10-20s | 20 | 17 | **3** | 502 | …dfa49(10) …a9668(7) | KEGAGALAN: kill -9 proses Node.js di i-002ae0312614a9668 via SSM Run Command |
| T+20-30s | 20 | 20 | 0 | - | …dfa49(10) …a9668(10) | SSM selesai (Success); systemd me-restart service secara otomatis |
| T+30-40s | 20 | 20 | 0 | - | …a9668(10) …dfa49(10) | |
| T+40-50s | 20 | 20 | 0 | - | …a9668(10) …dfa49(10) | |
| T+50-60s | 6 | 6 | 0 | - | …a9668(3) …dfa49(3) | Status target ALB: i-002ae0312614a9668=healthy, i-0a7b5b379ae3dfa49=healthy |

## Output SSM Run Command di i-002ae0312614a9668

```text
== sebelum ==
MainPID=5162
NRestarts=0
ActiveState=active
== kill -9 proses node ==
2026-12-10T10:13:29Z
== sesudah 8 detik ==
MainPID=26471
NRestarts=1
ActiveState=active
{"status":"ok","instanceId":"i-002ae0312614a9668","az":"us-east-1b","version":"1.0.0-de4ac20-release"}
Dec 10 10:13:29 ip-10-20-11-174.ec2.internal systemd[1]: temubarang.service: Consumed 1.694s CPU time.
Dec 10 10:13:32 ip-10-20-11-174.ec2.internal systemd[1]: temubarang.service: Scheduled restart job, restart counter is at 1.
Dec 10 10:13:32 ip-10-20-11-174.ec2.internal systemd[1]: Stopped temubarang.service - TemuBarang API.
Dec 10 10:13:32 ip-10-20-11-174.ec2.internal systemd[1]: temubarang.service: Consumed 1.694s CPU time.
Dec 10 10:13:32 ip-10-20-11-174.ec2.internal systemd[1]: Started temubarang.service - TemuBarang API.
```
