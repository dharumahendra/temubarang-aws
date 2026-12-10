# Bukti Uji Keamanan (Infrastruktur)

- Waktu uji: 2026-12-10T10:56:15Z (UTC)
- Stack: `temubarang` (us-east-1)
- Hasil: **25/25 PASS**

Diverifikasi langsung lewat AWS API (AWS CLI) dan uji koneksi dari mesin penguji di luar VPC aplikasi.

| # | Kontrol | Hasil | Bukti |
|---|---|---|---|
| 1 | RDS tidak dapat diakses publik (PubliclyAccessible=false) | PASS | PubliclyAccessible=False |
| 2 | RDS storage terenkripsi (KMS) | PASS | StorageEncrypted=True, KmsKeyId=...c2137ba7adc3 |
| 3 | Endpoint RDS ter-resolve ke IP privat VPC | PASS | temubarang-database-bldlei4r9igp.cb2fkt2kryaj.us-east-1.rds.amazonaws.com -> 10.20.21.242 |
| 4 | Koneksi langsung ke RDS:3306 dari luar VPC (mesin penguji) gagal | PASS | TIMEOUT setelah 5 dtk |
| 5 | Koneksi app->RDS wajib TLS terverifikasi CA Amazon RDS (sisi klien; DB_SSL tidak dimatikan) | PASS | parameter group default.mysql8.4 (default, lab menolak rds:ModifyDBParameterGroup); aplikasi memakai ssl={ca: aws-ssl-profiles, rejectUnauthorized:true, minVersion:TLSv1.2} |
| 6 | Backup otomatis RDS aktif (point-in-time recovery) | PASS | BackupRetentionPeriod=1 hari, LatestRestorableTime=12/10/2026 10:51:59 |
| 7 | Instance EC2 aplikasi tanpa IP publik (subnet privat) | PASS | i-0a7b5b379ae3dfa49=10.20.10.27/publik:tidak ada; i-002ae0312614a9668=10.20.11.174/publik:tidak ada |
| 8 | IMDSv2 wajib di semua instance (mitigasi SSRF) | PASS | i-0a7b5b379ae3dfa49: HttpTokens=required; i-002ae0312614a9668: HttpTokens=required |
| 9 | Volume EBS root terenkripsi | PASS | vol-07434b813993562b0 Encrypted=True; vol-09e7f94cfd1611fc4 Encrypted=True |
| 10 | EC2 memakai IAM instance profile (tanpa access key di server) | PASS | InstanceProfile=LabInstanceProfile |
| 11 | SG ALB: inbound hanya dari prefix list CloudFront (bukan 0.0.0.0/0) | PASS | prefix list: pl-3b927c52 |
| 12 | SG App: port 3000 hanya dari SG ALB, tanpa SSH/22 | PASS | sumber: sg-0e49d03eed35acc24 |
| 13 | SG DB: port 3306 hanya dari SG App | PASS | sumber: sg-0f2c3128db4410078 |
| 14 | S3 Block Public Access aktif (4/4) | PASS | {"BlockPublicAcls":true,"IgnorePublicAcls":true,"BlockPublicPolicy":true,"RestrictPublicBuckets":true} |
| 15 | S3 enkripsi default (SSE-S3) | PASS | SSEAlgorithm=AES256 |
| 16 | S3 versioning aktif (pemulihan objek terhapus) | PASS | Versioning=Enabled |
| 17 | Bucket policy menolak akses tanpa TLS (aws:SecureTransport=false) | PASS | Statement DenyInsecureTransport |
| 18 | Objek foto tidak bisa diunduh anonim tanpa presigned URL | PASS | GET https://temubarang-photobucket-y3hhvdkjytlr.s3.amazonaws.com/items/1/5fa0e5fa-f61c-45fb-bcdd-603dd6100a84.png -> HTTP 403 |
| 19 | Rahasia tersimpan terenkripsi di SSM Parameter Store: /temubarang/db-password | PASS | Type=SecureString, KeyId=alias/aws/ssm, nilai tidak pernah ditulis ke repo/log/user data |
| 20 | Rahasia tersimpan terenkripsi di SSM Parameter Store: /temubarang/api-key | PASS | Type=SecureString, KeyId=alias/aws/ssm, nilai tidak pernah ditulis ke repo/log/user data |
| 21 | Launch Template tidak memuat nilai rahasia (hanya nama parameter) | PASS | User data / Launch Template hanya berisi NAMA parameter (DB_PASSWORD_PARAM, API_KEY_PARAM), bukan nilainya |
| 22 | Tidak ada kredensial AWS / private key di repository (git grep) | PASS | pola AKIA/ASIA/aws_secret_access_key/aws_session_token/private key: 0 temuan (dikecualikan: file yang memuat regex pemindai itu sendiri) |
| 23 | CloudFront: viewer dipaksa HTTPS | PASS | ViewerProtocolPolicy=redirect-to-https, sertifikat default *.cloudfront.net (TLS) |
| 24 | CloudFront menambahkan header rahasia X-Origin-Verify ke origin | PASS | X-Origin-Verify=<rahasia 48 karakter> |
| 25 | Listener ALB: default action 403, hanya rule dengan header rahasia yang diteruskan | PASS | default=fixed-response/403; rule prioritas 1 = http-header X-Origin-Verify -> forward |

> Catatan run: pada run pertama (10:13Z) kontrol #22 FAIL karena `git grep` mencocokkan pola regex
> pemindai di `.github/workflows/ci.yml` (false positive, bukan kredensial). File itu dikecualikan,
> lalu uji diulang (run di atas, 10:56Z) dan hasilnya 25/25.

## Detail

### RDS (describe-db-instances, ringkas)

```
DBInstanceIdentifier : temubarang-database-bldlei4r9igp
Engine : mysql
EngineVersion : 8.4.11
DBInstanceClass : db.t3.micro
MultiAZ : False
PubliclyAccessible : False
StorageEncrypted : True
BackupRetentionPeriod : 1
Subnets : subnet-0013fd3bbbcabc2d1,subnet-0c00d3eb12828ce3e
SecurityGroups : sg-0ca3fb2454b6c70c7
```

### Aturan inbound security group

```
temubarang-DbSecurityGro sg-0ca3fb2454b6c70c7 tcp/3306 dari sg-0f2c3128db4410078
temubarang-AppSecurityGr sg-0f2c3128db4410078 tcp/3000 dari sg-0e49d03eed35acc24
temubarang-AlbSecurityGr sg-0e49d03eed35acc24 tcp/80 dari pl-3b927c52
```
