# Log Deployment (AWS Academy Sandbox, us-east-1)

Deployment dan pengujian dijalankan dari EC2 sementara `temubarang-deployer` (AL2023, `LabInstanceProfile`,
tanpa SSH) lewat `scripts/sandbox-run.sh`; perintah dikirim dengan **SSM Run Command**. Progres ditulis ke
`status.txt` di bucket privat `temubarang-evidence-<akun>`.

## status.txt (apa adanya)

```text
2026-12-10T09:38:24Z deploy mulai
2026-12-10T09:41:11Z deploy selesai rc=1
2026-12-10T09:44:13Z hapus stack gagal sebelumnya (ROLLBACK_FAILED)
2026-12-10T09:44:59Z stack lama terhapus:
2026-12-10T09:45:00Z deploy mulai
2026-12-10T09:47:47Z deploy selesai rc=1
2026-12-10T09:52:05Z hapus stack gagal sebelumnya (ROLLBACK_COMPLETE)
2026-12-10T09:52:18Z stack lama terhapus:
2026-12-10T09:52:18Z deploy mulai
2026-12-10T09:52:23Z deploy selesai rc=1
2026-12-10T09:54:51Z deploy mulai
2026-12-10T09:56:10Z deploy selesai rc=1
2026-12-10T09:58:24Z hapus stack gagal sebelumnya (ROLLBACK_COMPLETE)
2026-12-10T09:58:37Z stack lama terhapus:
2026-12-10T09:58:38Z deploy mulai
2026-12-10T10:08:57Z deploy selesai rc=0
2026-12-10T10:08:58Z npm ci (unit test)
2026-12-10T10:09:03Z tes mulai
2026-12-10T10:14:19Z tes selesai rc=1
2026-12-10T10:14:19Z SELESAI mode=all
2026-12-10T10:55:54Z retest mulai (infra + skenario C,D,E)
2026-12-10T11:02:40Z retest selesai rc=0
2026-12-10T11:02:41Z SELESAI mode=retest
```

## Penyebab kegagalan & perbaikan (dari event CloudFormation / log)

| Percobaan | Penyebab | Perbaikan di repo |
|---|---|---|
| 1 (09:38Z) | `secretsmanager:GetRandomPassword` ditolak untuk `LabRole`; rollback gagal karena `rds:DeleteDBParameterGroup` juga ditolak (ROLLBACK_FAILED) | Parameter group diberi `DeletionPolicy: Retain`; rahasia dibangkitkan di luar Secrets Manager |
| 2 (09:45Z) | `secretsmanager:CreateSecret` juga ditolak (Secrets Manager tidak diizinkan sama sekali di sandbox) | Opsi `SecretStore=ssm`: rahasia disimpan sebagai **SSM Parameter Store SecureString** (`deploy.ps1 -SsmSecrets`), aplikasi membaca `DB_PASSWORD_PARAM` / `API_KEY_PARAM` (rilis v1.1.0) |
| 3 (09:52Z) | Bug skrip: argumen `--tags` dipecah PowerShell menjadi array (gagal sebelum parameter dibuat) | Nilai rahasia dikirim lewat `file://` (tidak pernah muncul di argumen/log), tag di-quote |
| 4 (09:54Z) | `rds:ModifyDBParameterGroup` ditolak (parameter group kustom `require_secure_transport=1` tidak bisa dibuat) | Opsi `DbRequireTls=false` (`-NoDbParamGroup`): parameter group default, TLS dipaksa di sisi klien (CA RDS diverifikasi) |
| 5 (09:58Z) | **CREATE_COMPLETE** (48 resource) dalam ±10 menit | - |
| Tes (10:09Z) | Fungsional 17/17, keamanan app 23/23, infra 24/25 (false positive `git grep` pada regex CI), skenario A & B lulus; skenario C berhenti karena `autoscaling:StartInstanceRefresh` ditolak SCP | `git grep` mengecualikan file regex CI; skenario C memakai rolling replacement manual bila instance refresh diblokir |
| Retest (10:55Z) | Infra 25/25, skenario C, D, E lulus; persistensi 7/7 setelah tiap kejadian | - |

## Output stack (tanpa nilai rahasia)

| Key | Value |
|---|---|
| AppUrl | https://d3b03vz2t1i0qe.cloudfront.net |
| AlbDnsName | temubarang-alb-586380768.us-east-1.elb.amazonaws.com (akses langsung diblokir) |
| AutoScalingGroupName | temubarang-asg |
| DbEndpoint | temubarang-database-bldlei4r9igp.cb2fkt2kryaj.us-east-1.rds.amazonaws.com (privat) |
| ApiKeyParamName / DbPasswordParamName | /temubarang/api-key, /temubarang/db-password (SecureString) |
| CloudFrontDistributionId | EGZ3PUFAULB3U |
| AppLogGroupName | /temubarang/app |
