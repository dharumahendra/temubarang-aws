# Naskah Video Demo (target ±4 menit, batas 3–5 menit)

**Judul video:** `535960_Dharu Bintang Mahendratama_CC - Demo TemuBarang di AWS`
**Fokus:** API berjalan dan setiap layanan AWS terhubung. Tidak memakai UI web. Layar dibagi dua:
**terminal PowerShell** (menjalankan `scripts/demo-api.ps1`) dan **AWS Console** (bukti layanan di balik setiap langkah).
Rekam dengan OBS Studio atau Xbox Game Bar (`Win + Alt + R`), resolusi 1080p, dengan suara narasi.

---

## Persiapan (tidak direkam, ±10 menit)

1. **Sesi AWS Academy Sandbox aktif.** Lampu hijau dan sisa waktu > 30 menit; klik **Start Lab** untuk memperpanjang.
   Stack `temubarang` harus `CREATE_COMPLETE`. Sesi yang habis menghapus semua resource.
2. **Buka tab AWS Console ini berurutan:**
   1. CloudFormation → stack `temubarang` → tab **Resources**
   2. EC2 → **Target groups** → `temubarang-tg` → tab **Targets**
   3. EC2 → **Auto Scaling groups** → `temubarang-asg` → tab **Instance management**
   4. RDS → Databases → `temubarang-database-...` → tab **Connectivity & security**
   5. Systems Manager → **Parameter Store** (daftar parameter `/temubarang/...`)
   6. S3 → bucket `temubarang-photobucket-...` → folder `items/`
   7. EC2 → **Security groups** → `temubarang-AlbSecurityGroup-...` → tab **Inbound rules**
   8. CloudWatch → **Dashboards** → `temubarang-dashboard`
   9. CloudWatch → **Logs Insights** dengan log group `/temubarang/app` sudah dipilih dan query ini sudah ditempel:
      ```
      fields @timestamp, method, path, status, instance, reqId
      | filter msg = "http"
      | sort @timestamp desc
      | limit 20
      ```
3. **Siapkan terminal** (Windows Terminal/PowerShell). Perbesar font ke ±16 lalu masuk ke folder repo:
   ```powershell
   cd "D:\Mata_Kuliah\SEM 5\Tugas 14_Rekdat\temubarang-aws"
   ```
4. **Gladi tanpa API key** untuk memastikan semua hijau:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\demo-api.ps1 -ReadOnly -NoPause
   ```
5. **Masukkan API key** dengan cara yang tidak terlihat di layar:
   1. Parameter Store → `/temubarang/api-key` → **Show decrypted value** → salin → tutup kembali nilainya.
   2. Jalankan di terminal:
      ```powershell
      $env:TB_API_KEY = Get-Clipboard; Set-Clipboard -Value ' '; cls
      ```
6. Tutup notifikasi dan atur zoom browser 110–125%. Setelah itu **mulai rekam**.

Saat merekam, jalankan:
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\demo-api.ps1
```
Skrip berhenti di akhir setiap langkah (`[Enter] lanjut`). Gunakan jeda itu untuk pindah ke tab Console yang sesuai.
Baris "AWS Console:" di judul tiap langkah menunjukkan tab mana yang dibuka.

---

## Naskah

### 0:00 – 0:20 · Pembuka singkat
**Layar:** CloudFormation → Resources (tab 1). Gulir sekilas.

> "Saya Dharu Bintang Mahendratama, NIU 535960. Ini demo TemuBarang, REST API *lost & found* kampus di AWS. Semua resource ini dibuat dari satu stack CloudFormation: CloudFront, Application Load Balancer, EC2 Auto Scaling di dua Availability Zone, RDS MySQL, S3, SSM Parameter Store, dan CloudWatch. Langsung saya jalankan demonya."

### 0:20 – 0:50 · Langkah 1: CloudFront → ALB → EC2 → RDS
**Layar:** terminal (jalankan skrip), lalu Target group → Targets (tab 2).

> "Request pertama ke `/health` lewat URL CloudFront. Header `via` dan `x-cache` membuktikan request melewati CloudFront, lalu dijawab instance EC2 ini di us-east-1a. `/health/ready` mengecek koneksi ke database: `db: up`, jadi EC2 sudah terhubung ke RDS."
>
> *(pindah ke tab 2)* "Di target group ALB, dua instance berstatus *healthy*."

### 0:50 – 1:20 · Langkah 2: Load balancing di 2 AZ
**Layar:** terminal (tabel 10 request), lalu ASG → Instance management (tab 3).

> "Sepuluh request ke `/api/meta` dibagi ALB ke dua instance berbeda, satu di us-east-1a dan satu di us-east-1b. IP-nya privat. Setiap instance melaporkan database `mysql` siap dan penyimpanan `s3`."
>
> *(tab 3)* "Ini Auto Scaling Group-nya: dua instance InService di dua AZ, minimal 2 dan maksimal 4. Kalau satu mati, ASG menggantinya otomatis."

### 1:20 – 1:45 · Langkah 3: Data dari RDS
**Layar:** terminal, lalu RDS → Connectivity & security (tab 4).

> "`/api/stats` dan `/api/items` membaca data langsung dari RDS MySQL."
>
> *(tab 4)* "Database-nya ada di subnet privat: *Publicly accessible: No*, storage terenkripsi, dan security group-nya hanya menerima port 3306 dari security group aplikasi."

### 1:45 – 2:25 · Langkah 4: Operasi tulis + API key dari SSM
**Layar:** terminal, lalu Parameter Store (tab 5).

> "Membuat laporan baru. Tanpa API key ditolak 401, dengan key palsu ditolak 403. Dengan key yang benar, laporan tersimpan dengan status **201**. Field `createdBy` menunjukkan instance yang menulisnya, dan saat dibaca ulang datanya tetap sama karena disimpan di RDS, bukan di disk EC2."
>
> *(tab 5)* "API key dan password database disimpan sebagai **SecureString** di SSM Parameter Store, terenkripsi KMS. EC2 membacanya saat runtime lewat IAM instance profile, jadi tidak ada rahasia di kode maupun di user data."
> *(Jangan klik Show decrypted value.)*

### 2:25 – 3:05 · Langkah 5: Foto ke S3
**Layar:** terminal, lalu S3 → `items/` (tab 6). Refresh dan buka folder dengan id laporan tadi.

> "Upload foto: API memeriksa isi file, lalu menyimpannya ke S3. Hasilnya 201 dengan key objeknya. Saat foto diminta, API membalas **302** ke *presigned URL* S3 yang berlaku 5 menit. URL itu berhasil (200, image/png), sedangkan objek yang sama tanpa tanda tangan ditolak **403** karena bucket-nya privat."
>
> *(tab 6)* "Objeknya sudah ada di bucket, di folder `items/` sesuai id laporan."

### 3:05 – 3:20 · Langkah 6: Update & pencarian
**Layar:** terminal.

> "PATCH mengubah status menjadi `claimed`, lalu pencarian dan filter langsung menemukan laporan tadi."

### 3:20 – 3:45 · Langkah 7: Validasi & keamanan jaringan
**Layar:** terminal, lalu Security group ALB → Inbound rules (tab 7).

> "Input tidak valid ditolak 400 dengan detail error, dan percobaan SQL injection di path juga 400. Akses lewat HTTP dialihkan CloudFront ke HTTPS. Terakhir, ALB saya akses langsung tanpa CloudFront: *timeout*."
>
> *(tab 7)* "Karena security group ALB hanya menerima prefix list milik CloudFront, ALB tidak bisa diakses dari luar CloudFront."

### 3:45 – 3:55 · Langkah 8: Hapus
**Layar:** terminal.

> "DELETE membalas 204, lalu GET ke laporan yang sama membalas 404. Fotonya juga dihapus dari S3, tapi karena versioning aktif, versi lamanya masih bisa dipulihkan."

### 3:55 – 4:25 · Monitoring CloudWatch
**Layar:** CloudWatch Logs Insights (tab 9) → klik **Run query**, lalu dashboard (tab 8).

> "Semua request dari demo tadi tercatat di CloudWatch Logs: method, path, status, dan instance yang melayani. `reqId` di sini sama dengan X-Request-Id yang tampil di terminal." *(tunjuk satu baris POST 201)*
>
> *(tab 8)* "Dashboard menampilkan jumlah request ALB, host sehat, latensi, dan CPU RDS. Lonjakan barusan berasal dari demo ini. Alarm untuk host tidak sehat dan error 5xx dikirim ke SNS."

### 4:25 – 4:35 · Penutup
**Layar:** terminal dengan baris `SELESAI: ... sesuai harapan, 0 tidak sesuai`.

> "Semua endpoint dan layanan AWS berjalan dan saling terhubung. Pengujian otomatis lengkap ada di folder `docs/evidence` di repository, termasuk keamanan, persistensi, dan skenario kegagalan. Setelah video ini, semua resource AWS saya hapus. Terima kasih."

---

## Opsional (+30 detik, jika masih ada waktu): self-healing
Saat ditanya soal ketersediaan, tambahkan langkah ini sebelum penutup:
1. Buka EC2 → Instances, pilih satu instance `temubarang-app`, lalu **Instance state → Terminate**.
2. Di terminal, jalankan ulang hanya bagian load balancing:
   ```powershell
   1..10 | % { (curl.exe -s https://d3b03vz2t1i0qe.cloudfront.net/api/meta | ConvertFrom-Json).instanceId }
   ```
   > "Request tetap dilayani oleh instance yang tersisa."
3. ASG → tab **Activity**: muncul *Launching a new EC2 instance*.
   > "Auto Scaling langsung meluncurkan pengganti."

---

## Setelah merekam
1. Hapus API key dari sesi terminal: `Remove-Item Env:TB_API_KEY`.
2. Unggah video (YouTube *Unlisted* atau Google Drive "Anyone with the link"), lalu kirim link-nya agar dimasukkan ke README dan PDF.
3. **Cleanup:** AWS Console → Systems Manager → Run Command → jalankan ulang perintah terakhir pada instance `temubarang-deployer` dengan `MODE=cleanup`. Lalu terminate EC2 `temubarang-deployer` dan hapus bucket `temubarang-evidence-*`. Di Learner Lab biasa cukup `./scripts/cleanup.ps1`.
