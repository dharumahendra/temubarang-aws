<#
.SYNOPSIS
  Demo API TemuBarang langkah demi langkah untuk rekaman video (tanpa UI web).

.DESCRIPTION
  Memanggil semua endpoint API lewat CloudFront dan menampilkan bukti bahwa tiap layanan AWS terhubung:
  CloudFront (header x-cache/via), ALB + EC2 Auto Scaling di 2 AZ (X-Served-By / X-Served-AZ),
  RDS MySQL (data tersimpan & terbaca), S3 (upload foto + presigned URL), SSM Parameter Store (API key).
  Setiap langkah berhenti menunggu Enter supaya narasi dan perpindahan ke AWS Console bisa diatur.

  API key dibaca dari $env:TB_API_KEY, atau diminta lewat prompt tersembunyi. Nilainya tidak pernah
  dicetak dan tidak dimasukkan ke argumen curl (dikirim lewat file header sementara).

.EXAMPLE
  .\scripts\demo-api.ps1
  .\scripts\demo-api.ps1 -BaseUrl https://dxxxx.cloudfront.net -AlbDns temubarang-alb-123.us-east-1.elb.amazonaws.com
  .\scripts\demo-api.ps1 -NoPause
  .\scripts\demo-api.ps1 -ReadOnly      # gladi tanpa API key
#>
[CmdletBinding()]
param(
  [string]$BaseUrl = 'https://d3b03vz2t1i0qe.cloudfront.net',
  [string]$AlbDns = 'temubarang-alb-586380768.us-east-1.elb.amazonaws.com',
  [string]$Photo,
  [switch]$NoPause,
  [switch]$ReadOnly   # latihan tanpa API key: lewati langkah tulis (4, 5, 6, 8)
)

$ErrorActionPreference = 'Stop'
$BaseUrl = $BaseUrl.TrimEnd('/')
$work = Join-Path ([IO.Path]::GetTempPath()) ("tb-demo-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
$script:ok = 0; $script:bad = 0
$curlBin = if ($env:OS -eq 'Windows_NT') { 'curl.exe' } else { 'curl' }

# ---------- API key (tidak pernah ditampilkan) ----------
$apiKey = if ($ReadOnly) { 'tidak-dipakai' } else { $env:TB_API_KEY }
if (-not $apiKey) {
  $sec = Read-Host 'Tempel API key dari Parameter Store /temubarang/api-key (input disembunyikan)' -AsSecureString
  $apiKey = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
}
$keyHeaderFile = Join-Path $work 'key.txt'
[IO.File]::WriteAllText($keyHeaderFile, "x-api-key: $apiKey`n")
$badKeyHeaderFile = Join-Path $work 'badkey.txt'
[IO.File]::WriteAllText($badKeyHeaderFile, "x-api-key: kunci-palsu-123`n")

# ---------- helper ----------
function Write-Step([string]$no, [string]$title, [string]$console) {
  if ($env:DEMO_CLEAR) { Clear-Host }   # satu langkah per layar (untuk rekaman)
  Write-Host ''
  Write-Host ('=' * 78) -ForegroundColor DarkCyan
  Write-Host " LANGKAH $no  $title" -ForegroundColor Cyan
  if ($console) { Write-Host " AWS Console: $console" -ForegroundColor DarkGray }
  Write-Host ('=' * 78) -ForegroundColor DarkCyan
}

function Wait-Next {
  if (-not $NoPause) { [void](Read-Host '   [Enter] lanjut') }
}

function Invoke-Api {
  param(
    [string]$Method = 'GET', [string]$Path, [object]$Json, [string]$FormFile,
    [ValidateSet('none', 'valid', 'invalid')][string]$Key = 'none',
    [int[]]$Expect = @(200), [string]$Url, [switch]$Quiet, [int]$MaxTime = 20
  )
  $target = if ($Url) { $Url } else { "$BaseUrl$Path" }
  $hdr = Join-Path $work 'h.txt'; $body = Join-Path $work 'b.txt'
  $cargs = @('-s', '-X', $Method, '-D', $hdr, '-o', $body, '-w', '%{http_code} %{time_total}', '--max-time', "$MaxTime")
  $shown = "curl -X $Method $target"
  if ($Key -eq 'valid') { $cargs += @('-H', "@$keyHeaderFile"); $shown += ' -H "x-api-key: ********"' }
  if ($Key -eq 'invalid') { $cargs += @('-H', "@$badKeyHeaderFile"); $shown += ' -H "x-api-key: kunci-palsu-123"' }
  if ($null -ne $Json) {
    $jf = Join-Path $work 'req.json'
    $txt = if ($Json -is [string]) { $Json } else { $Json | ConvertTo-Json -Compress -Depth 5 }
    [IO.File]::WriteAllText($jf, $txt)
    $cargs += @('-H', 'Content-Type: application/json', '--data-binary', "@$jf")
    $shown += " -d '$txt'"
  }
  if ($FormFile) { $cargs += @('-F', "photo=@$FormFile;type=image/png"); $shown += " -F `"photo=@$(Split-Path -Leaf $FormFile)`"" }
  if (Test-Path $hdr) { Remove-Item $hdr }; if (Test-Path $body) { Remove-Item $body }
  if (-not $Quiet) { Write-Host "> $shown" -ForegroundColor DarkGray }

  $cargs += $target
  $ErrorActionPreference = 'Continue'
  $out = & $curlBin @cargs
  $exit = $LASTEXITCODE
  $res = [ordered]@{ Status = 0; Ms = 0; Headers = @{}; Text = ''; Json = $null; Error = $null }
  if ($exit -ne 0) {
    $res.Error = if ($exit -eq 28) { 'TIMEOUT (koneksi tidak dijawab)' } else { "curl exit $exit" }
  } else {
    $parts = ("$out".Trim()) -split ' '
    $res.Status = [int]$parts[0]; $res.Ms = [int]([double]$parts[1] * 1000)
    foreach ($line in (Get-Content $hdr)) {
      if ($line -match '^([A-Za-z0-9-]+):\s*(.*)$') { $res.Headers[$Matches[1].ToLower()] = $Matches[2].Trim() }
    }
    if (Test-Path $body) {
      $res.Text = [IO.File]::ReadAllText($body)
      if ($res.Headers['content-type'] -like 'application/json*' -and $res.Text) {
        try { $res.Json = $res.Text | ConvertFrom-Json } catch { }
      }
    }
  }
  $pass = ($Expect -contains $res.Status) -or ($Expect -contains 0 -and $res.Error)
  if ($pass) { $script:ok++ } else { $script:bad++ }
  if (-not $Quiet) {
    $mark = if ($pass) { '[OK]' } else { '[!!]' }
    $color = if ($pass) { 'Green' } else { 'Red' }
    if ($res.Error) {
      Write-Host "  $mark $($res.Error)" -ForegroundColor $color
    } else {
      $info = "  $mark HTTP $($res.Status)  ($($res.Ms) ms)"
      if ($res.Headers['x-served-by']) { $info += "  dilayani: $($res.Headers['x-served-by']) / $($res.Headers['x-served-az'])" }
      if ($res.Headers['x-cache']) { $info += "  [$($res.Headers['x-cache'])]" }
      Write-Host $info -ForegroundColor $color
    }
  }
  return [pscustomobject]$res
}

function Show-Json($obj) {
  if ($null -eq $obj) { return }
  ($obj | ConvertTo-Json -Depth 6) -split "`n" | ForEach-Object { Write-Host "     $_" }
}

function Write-Mark([bool]$pass, [string]$text) {
  if ($pass) { Write-Host "  [OK] $text" -ForegroundColor Green } else { Write-Host "  [!!] $text" -ForegroundColor Red }
}

function Hide-Sig([string]$u) {
  $u -replace '(X-Amz-(Signature|Credential|Security-Token)=)[^&]+', '$1<disamarkan>'
}

# ---------- foto contoh ----------
$demoPng = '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'
if (-not $Photo -and -not ($env:OS -eq 'Windows_NT')) {
  $Photo = Join-Path $work 'botol-minum.png'
  [IO.File]::WriteAllBytes($Photo, [Convert]::FromBase64String($demoPng))
}
if (-not $Photo -and $env:OS -eq 'Windows_NT') {
  $Photo = Join-Path $work 'botol-minum.png'
  try {
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object Drawing.Bitmap 480, 270
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.Clear([Drawing.Color]::FromArgb(15, 118, 110))
    $font = New-Object Drawing.Font 'Segoe UI', 22
    $g.DrawString("TemuBarang demo`nBotol minum biru`n$(Get-Date -Format 'yyyy-MM-dd HH:mm')", $font, [Drawing.Brushes]::White, 24, 50)
    $g.Dispose(); $bmp.Save($Photo, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
  } catch {
    # System.Drawing tidak tersedia (mis. pwsh tanpa libgdiplus): pakai PNG bawaan
    [IO.File]::WriteAllBytes($Photo, [Convert]::FromBase64String($demoPng))
  }
}

$marker = 'DEMO-' + (Get-Date -Format 'HHmmss')
Write-Host ''
Write-Host " TemuBarang API demo  |  target: $BaseUrl  |  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor White

try {
  # 1. CloudFront -> ALB -> EC2 -> RDS
  Write-Step '1' 'Health check: CloudFront -> ALB -> EC2 -> RDS' 'CloudFront distribution, Target group (2 healthy)'
  $r = Invoke-Api -Path '/health'; Show-Json $r.Json
  Write-Host "     via: $($r.Headers['via'])" -ForegroundColor DarkGray
  $r = Invoke-Api -Path '/health/ready'; Show-Json $r.Json
  Wait-Next

  # 2. Load balancing
  Write-Step '2' 'Load balancing ALB ke 2 instance EC2 di 2 Availability Zone' 'EC2 Auto Scaling group temubarang-asg (Instance management)'
  Write-Host '> 10x curl GET /api/meta' -ForegroundColor DarkGray
  $rows = for ($i = 1; $i -le 10; $i++) {
    $m = Invoke-Api -Path '/api/meta' -Quiet
    [pscustomobject]@{ '#' = $i; HTTP = $m.Status; Instance = $m.Json.instanceId; AZ = $m.Json.az; PrivateIP = $m.Json.privateIp; DB = "$($m.Json.db.driver)/ready=$($m.Json.db.ready)"; Storage = $m.Json.storage; ms = $m.Ms }
  }
  ($rows | Format-Table -AutoSize | Out-String).TrimEnd() | Write-Host
  $rows | Group-Object Instance | ForEach-Object { Write-Host "     $($_.Name): $($_.Count) request" -ForegroundColor Yellow }
  Wait-Next

  # 3. Baca data dari RDS
  Write-Step '3' 'Baca data dari RDS MySQL' 'RDS > temubarang-database (Connectivity & security)'
  $r = Invoke-Api -Path '/api/stats'; Show-Json $r.Json
  $r = Invoke-Api -Path '/api/items?limit=3'
  Write-Host "     total=$($r.Json.total)"
  ($r.Json.items | Select-Object id, type, status, title, location, hasPhoto | Format-Table -AutoSize | Out-String).TrimEnd() | Write-Host
  Wait-Next

  if (-not $ReadOnly) {
  # 4. Tulis data (API key dari SSM Parameter Store)
  Write-Step '4' 'Buat laporan baru (operasi tulis butuh API key dari SSM Parameter Store)' 'Systems Manager > Parameter Store (/temubarang/api-key = SecureString)'
  $item = @{ type = 'found'; title = "Botol minum biru [$marker]"; description = 'Botol stainless biru, ada stiker kampus'; location = 'Perpustakaan lt. 2'; contact = 'Pos satpam gedung A'; occurredOn = (Get-Date -Format 'yyyy-MM-dd') }
  $r = Invoke-Api -Method POST -Path '/api/items' -Json $item -Expect 401; Show-Json $r.Json
  $r = Invoke-Api -Method POST -Path '/api/items' -Json $item -Key invalid -Expect 403; Show-Json $r.Json
  $r = Invoke-Api -Method POST -Path '/api/items' -Json $item -Key valid -Expect 201
  $id = $r.Json.id
  if (-not $id) { Show-Json $r.Json; throw 'Laporan tidak terbuat: periksa API key (Parameter Store /temubarang/api-key).' }
  Show-Json ($r.Json | Select-Object id, type, status, title, location, createdBy, createdAt)
  Write-Host "     Location: $($r.Headers['location'])   X-Request-Id: $($r.Headers['x-request-id']) (cari di CloudWatch Logs)" -ForegroundColor DarkGray
  $r = Invoke-Api -Path "/api/items/$id"
  Write-Host "     dibaca ulang dari RDS oleh instance lain/sama: $($r.Headers['x-served-by'])" -ForegroundColor Yellow
  Wait-Next

  # 5. Foto ke S3
  Write-Step '5' 'Upload foto ke S3 (bucket privat) + akses lewat presigned URL' 'S3 > temubarang-photobucket-... > items/'
  $r = Invoke-Api -Method POST -Path "/api/items/$id/photo" -FormFile $Photo -Key valid -Expect 201
  Show-Json $r.Json.photo
  $r = Invoke-Api -Path "/api/items/$id/photo" -Expect 302
  $loc = $r.Headers['location']
  Write-Host "     redirect ke: $(Hide-Sig $loc)" -ForegroundColor Yellow
  $s3 = Invoke-Api -Url $loc -Quiet
  Write-Mark ($s3.Status -eq 200) "GET presigned URL S3 -> HTTP $($s3.Status), $($s3.Headers['content-type']), $($s3.Headers['content-length']) byte"
  $plain = Invoke-Api -Url ($loc -replace '\?.*$', '') -Expect 403 -Quiet
  Write-Mark ($plain.Status -eq 403) "GET objek S3 yang sama TANPA tanda tangan -> HTTP $($plain.Status) (bucket privat)"
  Wait-Next

  # 6. Update + pencarian
  Write-Step '6' 'Update status & pencarian' ''
  $r = Invoke-Api -Method PATCH -Path "/api/items/$id" -Json @{ status = 'claimed' } -Key valid
  Show-Json ($r.Json | Select-Object id, status, updatedAt, hasPhoto, photoUrl)
  $r = Invoke-Api -Path "/api/items?q=$marker"
  ($r.Json.items | Select-Object id, status, title, hasPhoto | Format-Table -AutoSize | Out-String).TrimEnd() | Write-Host
  $r = Invoke-Api -Path '/api/items?type=found&status=claimed&limit=1'
  Write-Host "     filter type=found&status=claimed -> total=$($r.Json.total)"
  Wait-Next
  }

  # 7. Validasi & kontrol keamanan
  Write-Step '7' 'Validasi input & kontrol keamanan jaringan' 'EC2 > Security groups (ALB hanya dari prefix list CloudFront)'
  if (-not $ReadOnly) { $r = Invoke-Api -Method POST -Path '/api/items' -Json @{ type = 'x'; title = 'a' } -Key valid -Expect 400; Show-Json $r.Json }
  $r = Invoke-Api -Path '/api/items/1%20OR%201=1' -Expect 400; Show-Json $r.Json
  $r = Invoke-Api -Url ($BaseUrl -replace '^https:', 'http:') -Expect 301
  Write-Host "     HTTP dialihkan ke: $($r.Headers['location'])" -ForegroundColor Yellow
  $r = Invoke-Api -Url "http://$AlbDns/health" -MaxTime 6 -Expect 0
  Write-Host '     ALB tidak bisa diakses langsung (security group hanya menerima CloudFront)' -ForegroundColor Yellow
  Wait-Next

  if (-not $ReadOnly) {
  # 8. Hapus
  Write-Step '8' 'Hapus laporan demo (foto di S3 jadi delete marker karena versioning)' 'S3 > Show versions'
  $r = Invoke-Api -Method DELETE -Path "/api/items/$id" -Key valid -Expect 204
  $r = Invoke-Api -Path "/api/items/$id" -Expect 404; Show-Json $r.Json
  }
}
finally {
  Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
  $apiKey = $null
}

Write-Host ''
$color = if ($script:bad -eq 0) { 'Green' } else { 'Red' }
Write-Host " SELESAI: $($script:ok) pemanggilan sesuai harapan, $($script:bad) tidak sesuai." -ForegroundColor $color
