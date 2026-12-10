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
  $out = & curl.exe @cargs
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
if (-not $Photo) {
  Add-Type -AssemblyName System.Drawing
  $Photo = Join-Path $work 'botol-minum.png'
  $bmp = New-Object Drawing.Bitmap 480, 270
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.Clear([Drawing.Color]::FromArgb(15, 118, 110))
  $font = New-Object Drawing.Font 'Segoe UI', 22
  $g.DrawString("TemuBarang demo`nBotol minum biru`n$(Get-Date -Format 'yyyy-MM-dd HH:mm')", $font, [Drawing.Brushes]::White, 24, 50)
  $g.Dispose(); $bmp.Save($Photo, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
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
