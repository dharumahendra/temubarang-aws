<#
.SYNOPSIS
  Uji persistensi + skenario kegagalan/pemulihan pada deployment TemuBarang.
  Selama setiap skenario, monitor memanggil API tiap ~0,5 detik untuk mengukur dampak ke pengguna.

  Skenario:
    A  EC2 instance di-terminate paksa  -> ALB mengalihkan trafik, ASG mengganti instance (self-healing)
    B  Proses Node.js di-kill -9 (SSM)   -> systemd me-restart otomatis
    C  Semua EC2 diganti (instance refresh) -> data tetap ada (stateless app tier)
    D  RDS reboot (database down)        -> API 503 terkendali, liveness tetap 200, pulih otomatis, data utuh
    E  Foto S3 terhapus tidak sengaja    -> dipulihkan dari versioning

.EXAMPLE
  ./scripts/test-failure-recovery.ps1                 # semua skenario (+-30 menit)
  ./scripts/test-failure-recovery.ps1 -Scenarios A,E  # sebagian
#>
param(
  [string]$StackName = 'temubarang',
  [string]$Region = 'us-east-1',
  [string[]]$Scenarios = @('A', 'B', 'C', 'D', 'E')
)
. "$PSScriptRoot/_common.ps1" -StackName $StackName -Region $Region

$o = Get-StackOutputs
Initialize-TestEnv $o
Push-Location $Root

function New-EventsFile([string]$Name) {
  $f = Join-Path $RawDir "$Name.events.jsonl"
  Write-Utf8 $f ''
  return $f
}
function Write-Report($Monitor, [string]$EventsFile, [string]$Out, [string]$Title, [string]$Intro, [string]$ExtraFile = '') {
  $a = @('tests/e2e/report-failover.mjs', '--raw', $Monitor.Out, '--events', $EventsFile, '--out', $Out, '--title', $Title, '--intro', $Intro, '--path', $Monitor.Path)
  if ($ExtraFile) { $a += @('--extra', $ExtraFile) }
  & node @a
}
function Get-HealthyTargets { (Get-TargetHealthMap $o).GetEnumerator() | Where-Object { $_.Value -eq 'healthy' } | ForEach-Object { $_.Key } }

# ---------- Seed persistensi ----------
if (($Scenarios -contains 'C') -or ($Scenarios -contains 'D') -or ($Scenarios -contains 'E')) {
  Write-Host "`n=== Seed data persistensi ===" -ForegroundColor Cyan
  & node tests/e2e/persistence.mjs seed
  if ($LASTEXITCODE -ne 0) { throw 'seed gagal' }
}

# ---------- A: terminate EC2 ----------
if ($Scenarios -contains 'A') {
  Write-Host "`n=== Skenario A: EC2 instance mati mendadak ===" -ForegroundColor Cyan
  $ev = New-EventsFile 'A-ec2'
  $victim = Get-HealthyTargets | Select-Object -First 1
  $victimAz = (Get-AsgInstanceMap $o)[$victim]
  $m = Start-AvailabilityMonitor 'A-ec2'
  Add-TestEvent $ev "Baseline: target healthy = $((Get-HealthyTargets) -join ', ')"
  Start-Sleep -Seconds 20
  Add-TestEvent $ev "KEGAGALAN: terminate paksa $victim ($victimAz) via EC2 API (mensimulasikan server mati)"
  & aws ec2 terminate-instances --instance-ids $victim --query 'TerminatingInstances[0].CurrentState.Name' --output text | Out-Null
  $sec = Watch-Recovery $o $ev -Desired 2 -TimeoutSec 900 -MustBeGone @($victim)
  Start-Sleep -Seconds 15
  Stop-AvailabilityMonitor $m
  $acts = Invoke-AwsJson autoscaling describe-scaling-activities --auto-scaling-group-name $o.AutoScalingGroupName --max-items 4
  $extra = Join-Path $RawDir 'A-ec2.extra.md'
  $tbl = "## Aktivitas Auto Scaling (describe-scaling-activities)`n`n| Mulai | Selesai | Status | Deskripsi | Penyebab |`n|---|---|---|---|---|`n"
  foreach ($x in $acts.Activities) { $tbl += "| $($x.StartTime) | $($x.EndTime) | $($x.StatusCode) | $($x.Description) | $(($x.Cause -replace '\|', '/').Substring(0, [Math]::Min(220, $x.Cause.Length)))... |`n" }
  Write-Utf8 $extra $tbl
  Write-Report $m $ev '04-failure-A-ec2-terminate.md' 'Uji Kegagalan A - Instance EC2 mati mendadak' `
    "**Skenario:** satu dari dua instance EC2 di-terminate paksa saat aplikasi melayani trafik.\n\n**Harapan:** ALB berhenti mengirim trafik ke instance yang mati, instance lain tetap melayani; Auto Scaling Group mendeteksi kapasitas kurang dan meluncurkan instance pengganti secara otomatis (self-healing).\n\n**Waktu pemulihan kapasitas penuh:** $sec detik sejak instance dimatikan." $extra
}

# ---------- B: proses crash ----------
if ($Scenarios -contains 'B') {
  Write-Host "`n=== Skenario B: proses aplikasi crash ===" -ForegroundColor Cyan
  $ev = New-EventsFile 'B-process'
  $victim = Get-HealthyTargets | Select-Object -First 1
  $m = Start-AvailabilityMonitor 'B-process'
  Start-Sleep -Seconds 15
  $params = Join-Path $RawDir 'B-ssm-params.json'
  Write-Utf8 $params (@{ commands = @(
        'echo "== sebelum =="; systemctl show temubarang -p ActiveState -p MainPID -p NRestarts',
        'echo "== kill -9 proses node =="; pkill -9 -f "src/server.js"; date -u +%FT%TZ',
        'sleep 8',
        'echo "== sesudah 8 detik =="; systemctl show temubarang -p ActiveState -p MainPID -p NRestarts',
        'curl -s http://127.0.0.1:3000/health; echo',
        'journalctl -u temubarang --since "-2min" --no-pager | tail -n 5'
      ) } | ConvertTo-Json)
  Add-TestEvent $ev "KEGAGALAN: kill -9 proses Node.js di $victim via SSM Run Command"
  $cmdId = Invoke-AwsText ssm send-command --instance-ids $victim --document-name AWS-RunShellScript --parameters "file://$params" --query Command.CommandId
  & aws ssm wait command-executed --command-id $cmdId --instance-id $victim 2>$null
  $inv = Invoke-AwsJson ssm get-command-invocation --command-id $cmdId --instance-id $victim
  Add-TestEvent $ev "SSM selesai ($($inv.Status)); systemd me-restart service secara otomatis"
  Start-Sleep -Seconds 25
  Add-TestEvent $ev "Status target ALB: $(((Get-TargetHealthMap $o).GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', ')"
  Stop-AvailabilityMonitor $m
  $extra = Join-Path $RawDir 'B-process.extra.md'
  Write-Utf8 $extra ("## Output SSM Run Command di $victim`n`n``````text`n" + $inv.StandardOutputContent.Trim() + "`n``````")
  Write-Report $m $ev '04-failure-B-process-crash.md' 'Uji Kegagalan B - Proses aplikasi crash (kill -9)' `
    "**Skenario:** proses Node.js di salah satu instance dimatikan paksa (SIGKILL) untuk mensimulasikan crash aplikasi.\n\n**Harapan:** unit systemd (Restart=always, RestartSec=3) menyalakan ulang proses dalam hitungan detik tanpa campur tangan manusia; NRestarts bertambah." $extra
}

# ---------- C: ganti semua instance ----------
if ($Scenarios -contains 'C') {
  Write-Host "`n=== Skenario C: semua instance EC2 diganti (instance refresh) ===" -ForegroundColor Cyan
  $ev = New-EventsFile 'C-refresh'
  $before = (Get-AsgInstanceMap $o).Keys -join ', '
  $m = Start-AvailabilityMonitor 'C-refresh'
  Add-TestEvent $ev "Instance sebelum refresh: $before"
  Start-Sleep -Seconds 10
  $prefs = Join-Path $RawDir 'C-prefs.json'
  Write-Utf8 $prefs '{"MinHealthyPercentage":100,"MaxHealthyPercentage":150,"InstanceWarmup":60}'
  $rid = & aws autoscaling start-instance-refresh --auto-scaling-group-name $o.AutoScalingGroupName --preferences "file://$prefs" --query InstanceRefreshId --output text 2>$null
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $prevA = @{}
  $mode = 'instance refresh'
  if ($LASTEXITCODE -ne 0 -or -not $rid) {
    # Lab dengan SCP yang menolak autoscaling:StartInstanceRefresh (mis. AWS Academy Sandbox):
    # rolling replacement manual -> ganti instance lama satu per satu, tunggu kapasitas sehat penuh sebelum lanjut.
    $mode = 'rolling replacement manual'
    Add-TestEvent $ev "StartInstanceRefresh ditolak oleh SCP lab -> rolling replacement manual (satu per satu, tunggu 2 target healthy sebelum lanjut)"
    foreach ($old in @((Get-AsgInstanceMap $o).Keys)) {
      Add-TestEvent $ev "Ganti instance lama $old (terminate; ASG meluncurkan pengganti)"
      & aws ec2 terminate-instances --instance-ids $old --query 'TerminatingInstances[0].CurrentState.Name' --output text | Out-Null
      [void](Watch-Recovery $o $ev -Desired 2 -TimeoutSec 900 -MustBeGone @($old))
    }
    $rid = $null
  } else {
    Add-TestEvent $ev "Instance refresh dimulai ($rid): semua instance lama diganti satu per satu (launch dulu, baru terminate)"
  }
  $last = ''
  while ($rid -and $sw.Elapsed.TotalMinutes -lt 25) {
    $r = (Invoke-AwsJson autoscaling describe-instance-refreshes --auto-scaling-group-name $o.AutoScalingGroupName --instance-refresh-ids $rid).InstanceRefreshes[0]
    $am = Get-AsgInstanceMap $o
    foreach ($k in $am.Keys) { if ($prevA[$k] -ne $am[$k]) { Add-TestEvent $ev "ASG instance $k -> $($am[$k])" } }
    foreach ($k in $prevA.Keys) { if (-not $am.ContainsKey($k)) { Add-TestEvent $ev "ASG instance $k -> keluar dari grup" } }
    $prevA = $am
    $cur = "$($r.Status) $($r.PercentageComplete)%"
    if ($cur -ne $last) { Add-TestEvent $ev "Instance refresh: $cur"; $last = $cur }
    if ($r.Status -in @('Successful', 'Failed', 'Cancelled', 'RollbackSuccessful')) { break }
    Start-Sleep -Seconds 10
  }
  [void](Watch-Recovery $o $ev -Desired 2 -TimeoutSec 300)
  Add-TestEvent $ev "Instance sesudah refresh: $((Get-AsgInstanceMap $o).Keys -join ', ')"
  Start-Sleep -Seconds 10
  Stop-AvailabilityMonitor $m
  Write-Report $m $ev '04-failure-C-instance-refresh.md' 'Uji C - Seluruh instance EC2 diganti (stateless app tier)' `
    "**Skenario:** seluruh instance EC2 diganti dengan instance baru ($mode; instance refresh MinHealthy 100% / MaxHealthy 150%, atau bila API itu diblokir SCP lab: terminate satu per satu dan menunggu pengganti sehat).\n\n**Harapan:** tidak ada data yang hilang karena state disimpan di RDS dan S3 (bukan disk EC2), dan pengguna tetap terlayani selama penggantian (rolling)."
  & node tests/e2e/persistence.mjs verify 'setelah SEMUA instance EC2 diganti' '02-persistence-2-after-instance-refresh.md'
}

# ---------- D: RDS reboot ----------
if ($Scenarios -contains 'D') {
  Write-Host "`n=== Skenario D: database down (RDS reboot) ===" -ForegroundColor Cyan
  $ev = New-EventsFile 'D-rds'
  $m = Start-AvailabilityMonitor 'D-rds' '/api/items?limit=1' '/health'
  Start-Sleep -Seconds 15
  Add-TestEvent $ev "KEGAGALAN: reboot RDS $($o.DbInstanceId) (database tidak tersedia sementara)"
  & aws rds reboot-db-instance --db-instance-identifier $o.DbInstanceId --query 'DBInstance.DBInstanceStatus' --output text | Out-Null
  $prev = ''
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($sw.Elapsed.TotalMinutes -lt 15) {
    $st = Invoke-AwsText rds describe-db-instances --db-instance-identifier $o.DbInstanceId --query 'DBInstances[0].DBInstanceStatus'
    if ($st -ne $prev) { Add-TestEvent $ev "Status RDS: $st"; $prev = $st }
    if ($st -eq 'available' -and $sw.Elapsed.TotalSeconds -gt 30) { break }
    Start-Sleep -Seconds 5
  }
  Start-Sleep -Seconds 30
  Add-TestEvent $ev "Target ALB setelah kejadian: $(((Get-TargetHealthMap $o).GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', ')"
  Stop-AvailabilityMonitor $m
  Write-Report $m $ev '04-failure-D-rds-reboot.md' 'Uji Kegagalan D - Database tidak tersedia (RDS reboot)' `
    "**Skenario:** instance RDS di-reboot saat aplikasi melayani trafik (database tidak tersedia sementara).\n\n**Harapan:** API mengembalikan **503 + Retry-After** yang terkendali (bukan hang/crash); endpoint liveness /health tetap 200 sehingga ALB/ASG **tidak** mengganti instance yang sebenarnya sehat (mencegah cascading failure); koneksi pulih otomatis lewat connection pool begitu RDS kembali, dan data tetap utuh."
  & node tests/e2e/persistence.mjs verify 'setelah RDS reboot' '02-persistence-3-after-rds-reboot.md'
}

# ---------- E: pemulihan objek S3 ----------
if ($Scenarios -contains 'E') {
  Write-Host "`n=== Skenario E: foto S3 terhapus -> pulihkan dari versioning ===" -ForegroundColor Cyan
  $state = Get-Content (Join-Path $Root 'tests/e2e/.state.json') -Raw | ConvertFrom-Json
  $item = $state.items[0]
  $bucket = $o.PhotoBucketName
  $key = Invoke-AwsText s3api list-objects-v2 --bucket $bucket --prefix "items/$($item.id)/" --query 'Contents[0].Key'
  function Get-PhotoStatus {
    try {
      $r = Invoke-WebRequest -UseBasicParsing -Uri "$($env:BASE_URL)/api/items/$($item.id)/photo" -TimeoutSec 20
      $sha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($r.RawContentStream.ToArray())).Replace('-', '').ToLower()
      return "HTTP $([int]$r.StatusCode), sha256 $($sha.Substring(0,16))... (cocok dgn asli: $($sha -eq $item.photoSha))"
    } catch { return "HTTP $([int]$_.Exception.Response.StatusCode) ($($_.Exception.Message.Split('.')[0]))" }
  }
  $rows = New-Object System.Collections.Generic.List[string]
  $rows.Add("| 1 | Kondisi awal: unduh foto laporan #$($item.id) | $(Get-PhotoStatus) |")
  $del = Invoke-AwsJson s3api delete-object --bucket $bucket --key $key
  $rows.Add("| 2 | KEGAGALAN: objek ``$key`` terhapus (``aws s3api delete-object``) | DeleteMarker=$($del.DeleteMarker), VersionId marker=$($del.VersionId) |")
  $rows.Add("| 3 | Unduh foto setelah terhapus | $(Get-PhotoStatus) |")
  $vers = Invoke-AwsJson s3api list-object-versions --bucket $bucket --prefix $key
  $verText = (@($vers.Versions | ForEach-Object { "versi $($_.VersionId) (IsLatest=$($_.IsLatest), $($_.Size) byte)" }) + @($vers.DeleteMarkers | ForEach-Object { "delete-marker $($_.VersionId) (IsLatest=$($_.IsLatest))" })) -join '<br>'
  $rows.Add("| 4 | Daftar versi objek (``list-object-versions``) | $verText |")
  & aws s3api delete-object --bucket $bucket --key $key --version-id $del.VersionId | Out-Null
  $rows.Add("| 5 | PEMULIHAN: hapus delete marker $($del.VersionId) | versi asli kembali menjadi versi terbaru |")
  Start-Sleep -Seconds 2
  $rows.Add("| 6 | Unduh foto setelah pemulihan | $(Get-PhotoStatus) |")
  $md = @"
# Uji Pemulihan E - Foto S3 terhapus tidak sengaja

- Waktu uji: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) (UTC)
- Bucket: ``$bucket`` (versioning aktif)

**Skenario:** objek foto dihapus langsung dari S3 (simulasi salah hapus / bug). **Harapan:** karena versioning aktif, penghapusan hanya membuat *delete marker*; versi asli bisa dipulihkan dan isinya identik (sha256 sama).

| Langkah | Aksi | Hasil |
|---|---|---|
$($rows -join "`n")
"@
  Write-Utf8 (Join-Path $EvidenceDir '04-failure-E-s3-versioning.md') $md
  $rows | ForEach-Object { Write-Host $_ }
}

Pop-Location
Write-Host "`nSelesai. Bukti di docs/evidence/" -ForegroundColor Green
