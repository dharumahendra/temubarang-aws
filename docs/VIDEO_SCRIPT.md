# Naskah Video Demo (target 4:30, batas 3–5 menit)

**Judul video:** `535960_Dharu Bintang Mahendratama_CC - Demo TemuBarang di AWS`
**Format:** layar 1080p + suara narasi (wajah opsional). Rekam dengan OBS Studio / Xbox Game Bar (`Win + Alt + R`).

---

## Persiapan sebelum merekam (±10 menit)

1. Pastikan sesi **Learner Lab aktif** (lampu hijau) dan stack `temubarang` berstatus `CREATE_COMPLETE` / `UPDATE_COMPLETE`.
2. Buka tab browser berikut **secara berurutan** (supaya tinggal pindah tab):
   1. `docs/img/architecture.png` (diagram)
   2. URL aplikasi CloudFront (`AppUrl` di output stack / `.deploy/outputs.json`)
   3. CloudFormation → stack `temubarang` → tab **Resources**
   4. EC2 → **Auto Scaling Groups** → `temubarang-asg` → tab **Instance management**
   5. EC2 → **Target Groups** → `temubarang-tg` → tab **Targets**
   6. RDS → Databases → instance `temubarang-...` → tab **Connectivity & security**
   7. S3 → bucket `temubarang-photobucket-...` → tab **Permissions**
   8. Secrets Manager → daftar secret (jangan klik *Retrieve secret value*)
   9. CloudWatch → Dashboards → `temubarang-dashboard`
   10. Folder `docs/evidence/` di GitHub (atau VS Code)
3. Ambil API key ke clipboard (jangan ditampilkan di layar):
   `aws secretsmanager get-secret-value --secret-id <ApiKeySecretArn> --query SecretString --output text`
   lalu tempel ke panel petugas **sebelum** mulai merekam, atau tempel saat merekam tanpa memperlihatkan isinya (kolomnya bertipe password).
4. Siapkan satu foto barang (JPG/PNG < 2 MB), misalnya foto botol minum.
5. Tutup notifikasi, perbesar zoom browser ke 110–125%.

---

## Naskah

### 0:00 – 0:20 · Pembukaan
**Layar:** halaman aplikasi TemuBarang (tab 2).

> "Halo, saya Dharu Bintang Mahendratama, NIU 535960. Ini demo tugas akhir Cloud Computing: **TemuBarang**, papan *lost & found* kampus. Masalahnya, laporan barang hilang di kampus tersebar di grup chat dan mudah tenggelam. TemuBarang menyatukannya dalam satu web dan REST API yang saya deploy di AWS Learner Lab dengan arsitektur tiga lapis yang *highly available*."

### 0:20 – 1:10 · Desain arsitektur & alasan pemilihan layanan
**Layar:** diagram arsitektur (tab 1). Arahkan kursor mengikuti alur dari kiri ke kanan.

> "Alurnya begini. Pengguna masuk lewat **CloudFront** dengan HTTPS. CloudFront meneruskan ke **Application Load Balancer** yang berada di dua Availability Zone. ALB hanya menerima trafik dari IP CloudFront dan hanya meneruskan request yang membawa header rahasia, jadi ALB tidak bisa diakses langsung.
>
> Aplikasi Node.js berjalan di **EC2 dalam Auto Scaling Group**: minimal dua instance di dua AZ, di **subnet privat tanpa IP publik**. Kalau satu instance mati, ASG menggantinya otomatis.
>
> Data disimpan di **RDS MySQL** di subnet data yang tidak punya route ke internet, terenkripsi, dan wajib TLS. Foto barang disimpan di **S3** yang privat, dengan versioning. Password database dan API key tidak ada di kode. Semuanya dibangkitkan dan disimpan di **Secrets Manager**. Monitoring memakai **CloudWatch**, dan seluruh infrastruktur ini dibuat dari satu template **CloudFormation**.
>
> Kenapa EC2 dan RDS, bukan serverless? Saya ingin kontrol penuh atas jaringan tiga lapis dan ingin mendemonstrasikan *self-healing* Auto Scaling. Trade-off-nya, biaya tetap lebih tinggi dan ada server yang perlu dikelola."

### 1:10 – 1:55 · Aplikasi berfungsi
**Layar:** aplikasi (tab 2).

1. Tunjuk badge **"Dilayani oleh i-xxxx"** dan chip **"10 request terakhir"**. Klik **Muat ulang** beberapa kali.
   > "Badge ini menunjukkan instance EC2 yang melayani request. Chip-nya berganti-ganti antara dua instance. Itu load balancing ALB."
2. Coba isi form tanpa API key, klik **Simpan**, dan tunjukkan toast **401**.
   > "Operasi tulis butuh API key, jadi tanpa key ditolak dengan 401."
3. Buka **Panel petugas**, tempel API key, lalu isi laporan baru (misalnya *Botol minum biru – Perpustakaan*) dan lampirkan foto. Klik **Simpan**.
   > "Dengan API key, laporan tersimpan ke RDS dan fotonya diunggah ke S3. Foto ini tampil lewat *presigned URL* yang berlaku lima menit, karena bucket-nya privat."
4. Klik **Tandai diklaim**, lalu tunjukkan statistik berubah. Coba filter **Ditemukan** dan pencarian.

### 1:55 – 3:00 · Walkthrough AWS Console
**Layar:** pindah tab satu per satu (±8 detik per tab).

1. **CloudFormation → Resources**:
   > "Semua resource, sekitar 45, berasal dari satu stack, jadi deploy dan cleanup bisa diulang dengan satu perintah."
2. **Auto Scaling Group → Instance management**:
   > "Dua instance InService, masing-masing di us-east-1a dan us-east-1b."
3. **Target group → Targets**:
   > "Keduanya *healthy* berdasarkan health check `/health` tiap 10 detik."
4. **RDS → Connectivity & security**:
   > "*Publicly accessible: No*, *Encryption: Enabled*, dan security group-nya hanya menerima port 3306 dari security group aplikasi."
5. **S3 → Permissions**:
   > "*Block all public access: On*, ditambah bucket policy yang menolak akses tanpa TLS. Di tab Properties, versioning aktif."
6. **Secrets Manager**:
   > "Tiga secret: kredensial database, API key, dan header rahasia CloudFront. Nilainya dibangkitkan otomatis oleh CloudFormation."
7. **CloudWatch dashboard**:
   > "Dashboard request ALB, host sehat/tidak sehat, latensi, instance ASG, dan CPU RDS. Ada juga alarm *unhealthy host*, error 5xx, dan CPU RDS yang terhubung ke SNS."

### 3:00 – 4:05 · Uji kegagalan langsung + bukti pengujian
**Layar:** EC2 Instances, lalu aplikasi, lalu target group/ASG, lalu `docs/evidence`.

1. Di **EC2 → Instances**, pilih salah satu instance `temubarang-app`, lalu **Instance state → Terminate**.
   > "Sekarang saya simulasikan server mati: satu instance saya terminate paksa."
2. Pindah ke aplikasi, klik **Muat ulang** berulang kali.
   > "Aplikasi tetap jalan. Semua request sekarang dilayani satu instance yang tersisa."
3. Pindah ke **Target group**: target lama berstatus *draining*. Di **ASG → Activity**, muncul *Launching a new EC2 instance*.
   > "ALB mengeluarkan instance yang mati, dan Auto Scaling langsung meluncurkan pengganti. Ini *self-healing* tanpa campur tangan saya."
4. Buka `docs/evidence/` dan tunjukkan sekilas tiga file:
   - `04-failure-A-ec2-terminate.md`: "Saat diuji dengan monitor tiap setengah detik, ketersediaannya **[isi % dari bukti]**, dan kapasitas pulih dalam **[isi detik]** detik."
   - `04-failure-D-rds-reboot.md`: "Saat database di-reboot, API membalas 503 dengan header Retry-After, bukan hang. Health check tetap 200 sehingga instance tidak diganti sia-sia, lalu aplikasi pulih otomatis."
   - `02-persistence-*.md`: "Data dan foto tetap utuh setelah **semua** instance EC2 diganti dan setelah RDS reboot. Itu karena aplikasinya *stateless*."
   - `03-security-*.md`: "Uji keamanan: SQL injection, XSS, file palsu, rate limit 429, akses langsung ke ALB dan RDS diblokir. Totalnya **[isi]** kontrol, semuanya PASS."

### 4:05 – 4:30 · Trade-off & cleanup
**Layar:** README bagian *Trade-off* dan *Cleanup*.

> "Beberapa trade-off untuk menghemat budget Learner Lab: NAT Gateway hanya satu, RDS single-AZ (Multi-AZ tinggal diaktifkan lewat parameter), dan koneksi CloudFront ke ALB masih HTTP karena Learner Lab tidak punya domain untuk sertifikat ACM. Mitigasinya prefix list dan header rahasia. Setelah video ini, semua resource saya hapus dengan `scripts/cleanup.ps1`. Script itu mengosongkan bucket, menghapus stack, lalu memverifikasi tidak ada resource berbayar yang tersisa. Terima kasih."

---

## Setelah merekam
1. Unggah video (YouTube *Unlisted* / Google Drive "Anyone with the link") dan tempel link-nya di README bagian **Video demo**.
2. Jalankan `./scripts/cleanup.ps1` lalu screenshot output verifikasinya (opsional, sebagai bukti cleanup).
3. Pastikan repository GitHub berstatus **Public**.
