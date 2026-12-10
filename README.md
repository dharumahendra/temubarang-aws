# TemuBarang: Lost & Found Kampus di AWS (Arsitektur 3-Tier High Availability)

| | |
|---|---|
| **Nama** | Dharu Bintang Mahendratama |
| **NIU** | 535960 |
| **Mata kuliah** | Cloud Computing (Tugas Akhir, individu) |
| **Platform** | AWS Academy (Cloud Foundations Sandbox untuk bukti; template juga mendukung Learner Lab), region `us-east-1` |
| **URL aplikasi (saat pengujian)** | https://d3b03vz2t1i0qe.cloudfront.net (resource dihapus setelah rekaman video) |
| **Video demo** | _<!-- VIDEO_URL -->(tautan video ditambahkan setelah rekaman)_ |

TemuBarang adalah web dan REST API untuk melaporkan barang **hilang** dan **ditemukan** di kampus, lengkap dengan foto.
Aplikasi di-deploy ke AWS dengan arsitektur tiga lapis (edge/web → aplikasi → data) yang tersebar di dua
Availability Zone. Seluruh infrastruktur ditulis sebagai kode (**CloudFormation**), lalu diuji dari sisi fungsi, persistensi data,
keamanan, dan skenario kegagalan/pemulihan.

---

## Daftar isi
1. [Kasus](#1-kasus)
2. [Arsitektur as-built](#2-arsitektur-as-built)
3. [Layanan AWS & alasan pemilihan](#3-layanan-aws--alasan-pemilihan)
4. [Keputusan desain & trade-off](#4-keputusan-desain--trade-off)
5. [Endpoint API](#5-endpoint-api)
6. [Struktur repository](#6-struktur-repository)
7. [Deployment](#7-deployment)
8. [Pengujian & bukti](#8-pengujian--bukti)
9. [Keamanan](#9-keamanan)
10. [Cleanup](#10-cleanup)
11. [Estimasi biaya](#11-estimasi-biaya)
12. [Keterbatasan & pengembangan lanjutan](#12-keterbatasan--pengembangan-lanjutan)

---

## 1. Kasus

**Masalah.** Laporan barang hilang/temuan di kampus tersebar di grup WhatsApp, story Instagram, dan papan pengumuman
pos satpam. Informasi cepat tenggelam, tidak bisa dicari, dan tidak jelas apakah barang sudah diambil pemiliknya.

**Pengguna.**

| Peran | Kebutuhan | Akses |
|---|---|---|
| Mahasiswa / umum | Melihat & mencari laporan, melihat foto barang | Baca (publik) |
| Petugas (satpam, admin fakultas) | Membuat laporan, unggah foto, menandai *diklaim/ditutup*, menghapus | Tulis (butuh API key) |

**Kebutuhan non-fungsional.** Tetap tersedia walau satu server/AZ bermasalah, data tidak hilang saat server diganti,
foto tidak bisa diakses sembarangan, rahasia tidak tersimpan di kode, dan biaya sesuai budget Learner Lab.

---

## 2. Arsitektur as-built

![Arsitektur as-built TemuBarang](docs/img/architecture.png)

> Sumber diagram: [`docs/img/architecture.svg`](docs/img/architecture.svg). Semua resource di diagram dibuat oleh
> [`infra/cloudformation.yaml`](infra/cloudformation.yaml).

**Alur request.**

```mermaid
flowchart LR
  U[Pengguna] -->|HTTPS| CF[CloudFront]
  CF -->|HTTP + X-Origin-Verify<br/>hanya dari prefix list CloudFront| ALB[ALB<br/>2 AZ, subnet publik]
  ALB -->|:3000| EC2A[EC2 AZ-a<br/>subnet privat]
  ALB -->|:3000| EC2B[EC2 AZ-b<br/>subnet privat]
  EC2A & EC2B -->|MySQL TLS :3306| RDS[(RDS MySQL 8.4<br/>subnet data terisolasi)]
  EC2A & EC2B -->|VPC gateway endpoint| S3[(S3 foto<br/>privat + versioning)]
  EC2A & EC2B -.->|via NAT| SM[Secrets Manager]
  EC2A & EC2B -.->|via NAT| CW[CloudWatch Logs/Metrics]
```

**Jaringan (VPC `10.20.0.0/16`, 2 AZ, 6 subnet).**

| Lapis | Subnet AZ-a | Subnet AZ-b | Route | Isi |
|---|---|---|---|---|
| Publik | 10.20.0.0/24 | 10.20.1.0/24 | 0.0.0.0/0 → Internet Gateway | ALB, NAT Gateway |
| Aplikasi (privat) | 10.20.10.0/24 | 10.20.11.0/24 | 0.0.0.0/0 → NAT; S3 → gateway endpoint | EC2 (Auto Scaling Group) |
| Data (terisolasi) | 10.20.20.0/24 | 10.20.21.0/24 | tanpa route ke internet | RDS MySQL |

**Security group (rantai least-privilege).**

| SG | Inbound | Sumber |
|---|---|---|
| `alb-sg` | TCP 80 | managed prefix list `com.amazonaws.global.cloudfront.origin-facing` |
| `app-sg` | TCP 3000 | `alb-sg` saja (tanpa SSH, akses admin lewat SSM Session Manager) |
| `db-sg` | TCP 3306 | `app-sg` saja |

---

## 3. Layanan AWS & alasan pemilihan

| Layanan | Peran di arsitektur | Alasan pemilihan |
|---|---|---|
| **Amazon VPC** (subnet, IGW, NAT Gateway, route table, VPC endpoint S3) | Isolasi jaringan 3 lapis di 2 AZ | Memisahkan lapis yang menghadap internet dari aplikasi dan data. Gateway endpoint S3 gratis dan membuat trafik foto tidak melewati NAT |
| **Amazon CloudFront** | Pintu masuk publik HTTPS | Sertifikat TLS default `*.cloudfront.net` (Learner Lab tidak punya domain/ACM), redirect HTTP→HTTPS, dan menyembunyikan ALB |
| **Elastic Load Balancing (ALB)** | Distribusi trafik + health check | Load balancing layer 7 lintas AZ, health check `/health`, connection draining, dan rule header untuk memblokir bypass |
| **Amazon EC2 + Auto Scaling** (Launch Template) | Lapis aplikasi Node.js | *Self-healing* (instance rusak diganti otomatis), scaling berdasarkan CPU, dan rolling update tanpa downtime |
| **Amazon RDS for MySQL 8.4** | Basis data relasional | Managed (backup otomatis, patch, PITR), enkripsi at-rest, TLS wajib. Data relasional dengan filter/pencarian cocok untuk SQL |
| **Amazon S3** | Penyimpanan foto + artefak rilis | Object storage yang tahan lama. Bucket privat + presigned URL, SSE-S3, dan versioning untuk pemulihan objek terhapus |
| **AWS Secrets Manager** | Password DB, API key, header rahasia CloudFront | Rahasia dibangkitkan otomatis oleh CloudFormation dan dibaca aplikasi saat runtime lewat IAM. Tidak ada rahasia di kode/repo |
| **Amazon CloudWatch** (Logs, Metrics, Alarms, Dashboard) + **SNS** | Observability | Log aplikasi terpusat, alarm *unhealthy host*/5xx/CPU RDS, dan dashboard untuk demo |
| **AWS Systems Manager** (Session Manager, Run Command) | Akses admin ke EC2 | Pengganti SSH, sehingga port 22 tidak dibuka sama sekali. Dipakai juga untuk uji *process crash* |
| **AWS CloudFormation** | Infrastructure as Code | Satu template = seluruh resource. Deploy, update, dan cleanup bisa diulang |
| **IAM** (`LabInstanceProfile`) | Identitas EC2 | Learner Lab melarang membuat role baru, jadi dipakai instance profile bawaan. Kredensial sementara diambil via IMDSv2 |

---

## 4. Keputusan desain & trade-off

| Keputusan | Alternatif | Alasan / trade-off |
|---|---|---|
| EC2 + ASG + ALB (bukan Lambda/ECS) | Serverless (API Gateway + Lambda + DynamoDB) | Ingin mendemonstrasikan HA klasik: multi-AZ, self-healing, rolling update, dan jaringan 3 lapis. **Trade-off:** ada biaya tetap & OS yang perlu dikelola (dimitigasi AMI AL2023 terbaru + bootstrap otomatis) |
| RDS MySQL | DynamoDB | Data terstruktur + pencarian/filter dengan SQL, transaksi ACID. **Trade-off:** skala tulis vertikal, biaya per jam |
| RDS **Single-AZ** (Multi-AZ opsional via parameter `DbMultiAZ`) | Multi-AZ | Hemat ±50% biaya DB dan waktu provisioning di Learner Lab. **Trade-off:** saat RDS reboot/gagal ada downtime DB ±1–3 menit (diuji di skenario D: aplikasi membalas 503 terkendali lalu pulih otomatis) |
| **Satu** NAT Gateway (di AZ-a) | NAT per AZ | Hemat biaya. **Trade-off:** jika AZ-a mati, EC2 di AZ-b kehilangan egress (aplikasi tetap melayani request karena RDS/S3 lewat jalur privat, tetapi Secrets Manager/CloudWatch tidak terjangkau) |
| CloudFront → ALB memakai HTTP | HTTPS end-to-end dengan sertifikat ACM | Learner Lab tidak punya domain untuk ACM. **Mitigasi:** SG ALB hanya menerima prefix list CloudFront + listener rule header rahasia (`X-Origin-Verify`). Di produksi: ACM + HTTPS origin atau CloudFront VPC Origin |
| Liveness `/health` **tanpa** cek DB untuk ALB/ASG | Health check yang ikut cek DB | Mencegah *cascading failure*: jika DB down, instance yang sehat tidak dibunuh massal oleh ASG. Readiness `/health/ready` (cek DB) dipakai saat bootstrap (`cfn-signal`) |
| API key untuk operasi tulis | Amazon Cognito / OIDC | Sederhana dan cukup untuk peran petugas. **Trade-off:** tidak ada identitas per pengguna. Pengembangan lanjutan: Cognito User Pool |
| Rate limit in-memory per instance | WAF rate-based rule / Redis | Tanpa biaya tambahan. **Trade-off:** kuota efektif = N instance × limit. Produksi: AWS WAF |
| Paket aplikasi (+ `node_modules`) di S3, EC2 bootstrap via user data | AMI custom / container (ECS) | Rilis versi = objek S3 baru + rolling update ASG. **Trade-off:** boot ±2 menit karena instal Node.js via `dnf` |
| Tanpa cache CloudFront untuk API | Cache GET | Data selalu segar (penting untuk status klaim). **Trade-off:** tidak ada offload ke edge |

---

## 5. Endpoint API

Base URL: `https://<distribusi>.cloudfront.net` (output `AppUrl`). Respons dalam JSON. Header `x-api-key` wajib untuk operasi tulis.

| Method | Path | Auth | Deskripsi | Respons sukses |
|---|---|---|---|---|
| GET | `/health` | – | Liveness (dipakai health check ALB), tidak menyentuh DB | 200 `{status, instanceId, az, version}` |
| GET | `/health/ready` | – | Readiness: cek koneksi RDS | 200 / 503 |
| GET | `/api/meta` | – | Info instance yang melayani, versi, status DB/storage | 200 |
| GET | `/api/items` | – | Daftar laporan. Query: `type=lost\|found`, `status=open\|claimed\|closed`, `q` (cari), `limit` (1–100), `offset` | 200 `{total, items[]}` |
| GET | `/api/items/:id` | – | Detail laporan | 200 / 404 |
| POST | `/api/items` | API key | Buat laporan `{title, type, location, contact, description?, occurredOn?, status?}` | 201 |
| PATCH | `/api/items/:id` | API key | Ubah sebagian field (mis. `{status:"claimed"}`) | 200 |
| DELETE | `/api/items/:id` | API key | Hapus laporan (+ foto) | 204 |
| POST | `/api/items/:id/photo` | API key | Unggah foto `multipart/form-data` field `photo` (JPEG/PNG/WEBP, ≤ 2 MB, dicek dari *magic bytes*) | 201 |
| GET | `/api/items/:id/photo` | – | Redirect 302 ke presigned URL S3 (berlaku 5 menit) | 302 |
| GET | `/api/stats` | – | Statistik per jenis & status | 200 |
| GET | `/` | – | Frontend web (HTML/JS statis) | 200 |

Kode error: `400` validasi, `401` tanpa API key, `403` API key salah, `404`, `413` payload/foto terlalu besar,
`415` bukan gambar, `429` rate limit, `503` database tidak tersedia (+ `Retry-After`). Setiap respons membawa header
`X-Request-Id`, `X-Served-By` (instance EC2), dan `X-Served-AZ`.

**Contoh (PowerShell / curl):**

```bash
BASE=https://dxxxxxxxx.cloudfront.net
KEY=$(aws secretsmanager get-secret-value --secret-id <ApiKeySecretArn> --query SecretString --output text | jq -r .apiKey)

curl -s $BASE/api/items?type=lost
curl -s -X POST $BASE/api/items -H "x-api-key: $KEY" -H "Content-Type: application/json" \
  -d '{"title":"Dompet coklat","type":"lost","location":"Perpustakaan","contact":"Pos satpam"}'
curl -s -X POST $BASE/api/items/1/photo -H "x-api-key: $KEY" -F "photo=@dompet.jpg"
curl -s -X PATCH $BASE/api/items/1 -H "x-api-key: $KEY" -H "Content-Type: application/json" -d '{"status":"claimed"}'
```

---

## 6. Struktur repository

```
app/                      Aplikasi Node.js 22 + Express
  src/app.js              Route, middleware keamanan, error handler
  src/server.js           Bootstrap: IMDSv2, Secrets Manager, retry DB, graceful shutdown
  src/repo/mysql.js       Repository RDS MySQL (query berparameter, skema otomatis)
  src/repo/memory.js      Repository in-memory (unit test / dev lokal)
  src/storage/s3.js       Upload foto + presigned URL
  src/validation.js       Validasi input & deteksi tipe gambar (magic bytes)
  public/                 Frontend (HTML/CSS/JS tanpa framework)
  test/                   Unit & API test (node --test)
infra/cloudformation.yaml Seluruh infrastruktur AWS (IaC)
scripts/deploy.ps1        Build paket → upload S3 → deploy/update stack
scripts/cleanup.ps1       Hapus semua resource + verifikasi
scripts/run-all-tests.ps1 Jalankan seluruh pengujian → docs/evidence/
scripts/demo-api.ps1      Demo API langkah demi langkah untuk video (tanpa UI)
scripts/test-*.ps1        Uji keamanan infrastruktur & kegagalan/pemulihan
tests/e2e/                Uji end-to-end (fungsional, keamanan, persistensi, monitor ketersediaan)
docs/evidence/            Bukti pengujian (log request/response, timeline failover)
docs/img/                 Diagram arsitektur (SVG/PNG) & screenshot
docs/VIDEO_SCRIPT.md      Naskah video demo (API + AWS Console)
.github/workflows/ci.yml  CI: unit test, cfn-lint, pemindaian kredensial
```

**Dependensi aplikasi** (`app/package.json`): `express`, `helmet`, `express-rate-limit`, `multer`, `mysql2`,
`@aws-sdk/client-s3`, `@aws-sdk/s3-request-presigner`, `@aws-sdk/client-secrets-manager`. Tidak ada dependensi dev.
Test memakai `node:test` bawaan.

---

## 7. Deployment

### Prasyarat
- AWS Academy **Learner Lab** aktif (Start Lab → lampu hijau)
- Windows PowerShell 5.1+/PowerShell 7, **AWS CLI v2**, **Node.js ≥ 20**, `git`, `tar` (bawaan Windows 10+)
- Kredensial Learner Lab: **AWS Details → AWS CLI → Show**, salin ke `~/.aws/credentials` (berlaku ±4 jam, **jangan di-commit**)

### Langkah

```powershell
git clone https://github.com/dharumahendra/temubarang-aws.git
cd temubarang-aws

# 1. (opsional) uji lokal tanpa AWS
cd app; npm ci; npm test
$env:DB_DRIVER='memory'; $env:API_KEY='kunci-lokal-minimal-16-karakter'; npm start   # http://localhost:3000
cd ..

# 2. Deploy ke AWS (±20 menit pertama kali: RDS, NAT, CloudFront)
./scripts/deploy.ps1
#   - membuat bucket artefak, membangun app-<versi>.tar.gz (src + node_modules produksi), mengunggah ke S3
#   - mencari prefix list CloudFront, lalu `aws cloudformation deploy`
#   - mencetak output (AppUrl, ALB, RDS, bucket, ARN secret) dan menyimpannya ke .deploy/outputs.json (di-.gitignore)

# 3. Ambil API key untuk panel petugas (jangan disebar)
aws secretsmanager get-secret-value --secret-id <ApiKeySecretArn> --query SecretString --output text

# 4. Jalankan seluruh pengujian & kumpulkan bukti (±35 menit)
./scripts/run-all-tests.ps1
```

Opsi `deploy.ps1`: `-NoCloudFront` (ALB publik HTTP), `-NoNat` (EC2 diberi IP publik, lebih murah), `-MultiAZ` (RDS Multi-AZ),
`-AlarmEmail you@example.com`, `-DisableRollback` (untuk debugging).

### Jalur alternatif: AWS Academy Sandbox tanpa CloudShell (yang dipakai untuk bukti di repo ini)

Deployment bukti di repo ini dijalankan di **AWS Academy Cloud Foundations – Sandbox** (us-east-1). Di lingkungan itu
CloudShell dan WebSocket Session Manager tidak bisa dibuka dari jaringan penguji, upload file lewat Console dibatasi,
dan **Secrets Manager tidak diizinkan** untuk `LabRole` (`CreateSecret`/`GetRandomPassword` ditolak). Solusinya, tanpa
menyalin kredensial ke mana pun:

1. Luncurkan satu EC2 sementara **`temubarang-deployer`** (AL2023, t3.small, `LabInstanceProfile`, tanpa key pair/SSH)
   dengan user data:
   ```bash
   #!/bin/bash
   curl -fsSL https://raw.githubusercontent.com/dharumahendra/temubarang-aws/main/scripts/deployer-userdata.sh | bash
   ```
2. [`scripts/deployer-userdata.sh`](scripts/deployer-userdata.sh) memasang git, Node.js 22, dan PowerShell 7, meng-clone
   repo, lalu menjalankan [`scripts/sandbox-run.sh`](scripts/sandbox-run.sh):
   `deploy.ps1 -ArtifactUrl <aset GitHub Release v1.1.0> -SsmSecrets`, kemudian `run-all-tests.ps1`.
3. Progres (`status.txt`), log, dan bundel bukti diunggah ke bucket privat `temubarang-evidence-<akun>` lalu disalin
   ke `docs/evidence/`. Perintah lanjutan (mis. `MODE=cleanup`) dikirim lewat **SSM Run Command**.

`-ArtifactUrl` membuat EC2 mengunduh paket aplikasi dari GitHub Release (lewat NAT), bukan dari bucket artefak S3.
`-SsmSecrets` (parameter template `SecretStore=ssm`) membangkitkan password DB dan API key dengan RNG kriptografis,
lalu menyimpannya sebagai **SSM Parameter Store `SecureString`** (terenkripsi KMS `aws/ssm`) dengan nama
`/<stack>/db-password` dan `/<stack>/api-key`. RDS membacanya lewat dynamic reference `{{resolve:ssm-secure:...}}`,
sedangkan aplikasi membacanya saat runtime (`GetParameter WithDecryption`) lewat instance profile. User data hanya
berisi **nama** parameter. Header rahasia CloudFront→ALB dikirim sebagai parameter **NoEcho**. Di Learner Lab biasa,
default-nya tetap Secrets Manager (`SecretStore=secretsmanager`, `GenerateSecretString`).

`-NoDbParamGroup` (`DbRequireTls=false`) dipakai karena sandbox juga menolak `rds:ModifyDBParameterGroup`. RDS memakai
parameter group default, sedangkan TLS tetap dipaksa **di sisi klien**: aplikasi hanya terhubung dengan TLS ≥ 1.2 dan memverifikasi
sertifikat memakai CA bundle Amazon RDS (`rejectUnauthorized: true`). Di Learner Lab biasa, default-nya parameter group kustom
`require_secure_transport=1` (TLS dipaksa di sisi server).

**Update aplikasi.** Ubah kode → jalankan `./scripts/deploy.ps1` lagi. Versi baru diunggah sebagai objek S3 baru,
parameter `ArtifactKey` berubah, Launch Template mendapat versi baru, lalu CloudFormation melakukan **rolling update**
ASG (`MinInstancesInService = 2`, satu per satu, menunggu `cfn-signal` dari instance baru) **tanpa downtime**.

**Bagaimana EC2 dikonfigurasi (user data, Amazon Linux 2023).** Instal Node.js 22 + CloudWatch agent → unduh artefak dari S3
(via gateway endpoint) → tulis `/etc/temubarang.env` (hanya endpoint & ARN, bukan rahasia) → service systemd
(`Restart=always`, sandboxing `ProtectSystem=strict`) → kirim log ke CloudWatch → tunggu `/health/ready` → `cfn-signal`.

---

## 8. Pengujian & bukti

Semua bukti berada di [`docs/evidence/`](docs/evidence/) dan dihasilkan otomatis oleh `scripts/run-all-tests.ps1`
terhadap deployment nyata. API key disamarkan (`****xxxx`) dan tanda tangan presigned URL disembunyikan di semua log.

<!-- EVIDENCE_SUMMARY_START -->
Ringkasan hasil pengujian terhadap deployment nyata (10 Desember 2026, stack `temubarang`, us-east-1):

| Berkas | Isi | Hasil |
|---|---|---|
| [`00-unit-tests.md`](docs/evidence/00-unit-tests.md) | Unit/API test (`node --test`) | **17/17 PASS** |
| [`01-functional.md`](docs/evidence/01-functional.md) | Uji fungsional seluruh endpoint lewat CloudFront + distribusi load balancer | **17/17 PASS**; 30 request terbagi ke 2 instance (16/14) |
| [`02-persistence-1-seed.md`](docs/evidence/02-persistence-1-seed.md) | Data penanda (3 laporan + foto) | **7/7 PASS** |
| [`02-persistence-2-after-instance-refresh.md`](docs/evidence/02-persistence-2-after-instance-refresh.md) | Data & foto setelah **semua** EC2 diganti | **7/7 PASS**, sha256 foto identik |
| [`02-persistence-3-after-rds-reboot.md`](docs/evidence/02-persistence-3-after-rds-reboot.md) | Data & foto setelah RDS reboot | **7/7 PASS** |
| [`03-security-app.md`](docs/evidence/03-security-app.md) | Auth, validasi, SQLi, XSS, upload palsu, header, HTTPS, bypass ALB, rate limit | **23/23 PASS** |
| [`03-security-infra.md`](docs/evidence/03-security-infra.md) | RDS privat & terenkripsi, SG berantai, IMDSv2, EBS, S3, SSM SecureString, CloudFront/ALB | **25/25 PASS** |
| [`04-failure-A-ec2-terminate.md`](docs/evidence/04-failure-A-ec2-terminate.md) | 1 dari 2 EC2 di-terminate paksa → failover ALB + self-healing ASG | Ketersediaan **96,5%**, maks. 2 error beruntun, kapasitas pulih **106 dtk** |
| [`04-failure-B-process-crash.md`](docs/evidence/04-failure-B-process-crash.md) | Proses Node.js di-`kill -9` → systemd restart | Ketersediaan **97,1%**, NRestarts 0→1 dalam ±3 dtk |
| [`04-failure-C-instance-refresh.md`](docs/evidence/04-failure-C-instance-refresh.md) | Semua instance diganti bergilir | Ketersediaan **96,0%**, data utuh |
| [`04-failure-D-rds-reboot.md`](docs/evidence/04-failure-D-rds-reboot.md) | Database down → 503 terkendali, pulih otomatis | 21 respons 503 (±11 dtk), liveness 185/185, tanpa penggantian instance |
| [`04-failure-E-s3-versioning.md`](docs/evidence/04-failure-E-s3-versioning.md) | Foto terhapus → dipulihkan dari S3 versioning | 200 → 404 → **200** (sha256 sama) |
| [`05-deployment-log.md`](docs/evidence/05-deployment-log.md) | Riwayat deploy, izin sandbox yang ditolak, dan perbaikannya | CREATE_COMPLETE (48 resource) |

Screenshot AWS Console & aplikasi: [`docs/img/screenshots/`](docs/img/screenshots/).<!-- EVIDENCE_SUMMARY_END -->

---

## 9. Keamanan

| Lapisan | Kontrol |
|---|---|
| Edge | HTTPS via CloudFront (redirect HTTP→HTTPS), HSTS, ALB hanya menerima prefix list CloudFront **dan** header rahasia (default action 403) |
| Jaringan | EC2 di subnet privat tanpa IP publik; RDS di subnet tanpa route internet; rantai SG ALB→App→DB; tidak ada port SSH (SSM Session Manager) |
| Identitas & rahasia | IAM instance profile (tanpa access key di server), IMDSv2 wajib; password DB, API key, dan header origin dibangkitkan acak & disimpan di Secrets Manager (atau SSM SecureString/KMS pada mode `SecretStore=ssm`), tidak pernah di kode/user data |
| Data | RDS terenkripsi (KMS) + TLS wajib (`require_secure_transport=1` di server bila `DbRequireTls=true`, dan selalu di klien: TLS ≥ 1.2 dengan CA RDS diverifikasi), backup otomatis/PITR; S3 Block Public Access, SSE-S3, versioning, deny non-TLS, presigned URL 5 menit; EBS terenkripsi |
| Aplikasi | API key (perbandingan *timing-safe*) untuk operasi tulis, validasi skema + tolak field asing (mass assignment), query berparameter (anti SQLi), frontend `textContent` + CSP `script-src 'self'` (anti XSS), cek *magic bytes* + batas 2 MB untuk upload, body JSON ≤ 10 KB, rate limit (120/menit baca, 30/menit tulis), `helmet` security headers, error tanpa stack trace |
| Repository | `.gitignore` untuk kredensial/output, CI memindai pola access key/private key |

---

## 10. Cleanup

Wajib dilakukan setelah pengambilan bukti dan rekaman video selesai:

```powershell
./scripts/cleanup.ps1          # minta konfirmasi (ketik: hapus)
```

Script ini (1) mengosongkan bucket foto **termasuk semua versi & delete marker**, (2) menghapus stack CloudFormation
(CloudFront, ALB, NAT Gateway + Elastic IP, ASG/EC2, RDS tanpa final snapshot, secret, alarm, dashboard, VPC),
(3) menghapus bucket artefak, lalu (4) **memverifikasi** tidak ada EC2/RDS/ALB/NAT/CloudFront yang tersisa.
DB parameter group sengaja ber-`DeletionPolicy: Retain`, karena sebagian lab menolak `rds:DeleteDBParameterGroup`.
Resource ini tidak berbayar dan ikut terhapus saat sesi sandbox di-reset. Di sandbox, terminate juga EC2
`temubarang-deployer` dan kosongkan/hapus bucket `temubarang-evidence-*`.

Cleanup manual (jika script tidak bisa dipakai): kosongkan bucket `temubarang-photobucket-*` (Console → Empty) →
CloudFormation → stack `temubarang` → **Delete** → hapus bucket `temubarang-artifacts-*` → cek EC2, RDS, VPC → NAT
gateways, dan CloudFront sudah kosong.

---

## 11. Estimasi biaya

Perkiraan harga on-demand us-east-1 (dibulatkan) dengan konfigurasi default:

| Resource | Per jam | Per hari (24 jam) |
|---|---|---|
| 2 × EC2 t3.micro | $0.0208 | $0.50 |
| RDS db.t3.micro Single-AZ + 20 GB gp2 | ~$0.019 | ~$0.46 |
| ALB (+ LCU minimal) | ~$0.025 | ~$0.60 |
| NAT Gateway + Elastic IP | ~$0.050 | ~$1.20 |
| CloudFront, S3, Secrets Manager (3 secret), CloudWatch | ≈ $0 – 0.01 | ~$0.15 |
| **Total** | **≈ $0.12/jam** | **≈ $2.9/hari** |

Dengan budget Learner Lab, biaya ini aman untuk beberapa hari pengujian. Biaya terbesar adalah NAT Gateway dan ALB
yang tetap berjalan walau sesi lab berhenti, sehingga **cleanup wajib**. Mode hemat: `deploy.ps1 -NoNat` (EC2
ber-IP publik, inbound tetap hanya dari ALB).

---

## 12. Keterbatasan & pengembangan lanjutan

- **Learner Lab:** tidak bisa membuat IAM role (memakai `LabInstanceProfile`), tidak ada domain/ACM, sesi 4 jam
  (EC2 berhenti saat sesi berakhir dan menyala lagi saat lab dimulai).
- **AWS Academy Sandbox (lingkungan bukti):** Secrets Manager, `rds:ModifyDBParameterGroup`/`DeleteDBParameterGroup`,
  CloudShell, dan pembuatan IAM role tidak diizinkan. RDS hanya single-AZ gp2, dan sesi 3 jam setelah itu semua resource
  di-reset. Karena itu deployment bukti memakai `SecretStore=ssm`, `DbRequireTls=false`, dan EC2 deployer (lihat §7).
- HTTPS end-to-end dengan domain sendiri + ACM di ALB, atau **CloudFront VPC Origin** agar ALB bisa internal.
- **AWS WAF** (managed rules + rate-based rule) di CloudFront menggantikan rate limit in-memory.
- **Cognito** untuk login petugas per akun, menggantikan API key bersama.
- RDS **Multi-AZ** + rotasi otomatis secret, NAT per AZ, dan pipeline CI/CD (CodePipeline/GitHub Actions OIDC) untuk deploy otomatis.
