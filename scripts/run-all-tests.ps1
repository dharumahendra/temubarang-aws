<#
.SYNOPSIS
  Menjalankan seluruh pengujian terhadap stack yang sudah ter-deploy dan menyimpan bukti di docs/evidence/.
  Urutan: unit test -> fungsional -> keamanan aplikasi -> keamanan infrastruktur -> persistensi & kegagalan/pemulihan.
#>
param(
  [string]$StackName = 'temubarang',
  [string]$Region = 'us-east-1',
  [switch]$SkipFailure
)
. "$PSScriptRoot/_common.ps1" -StackName $StackName -Region $Region
$o = Get-StackOutputs
Initialize-TestEnv $o
Push-Location $Root
$summary = [ordered]@{}

Write-Host "`n=== 0. Unit test (node --test) ===" -ForegroundColor Cyan
Push-Location app
$unit = (& npm test 2>&1) -join "`n"
$summary['Unit test'] = $LASTEXITCODE
Pop-Location
Write-Utf8 (Join-Path $EvidenceDir '00-unit-tests.md') ("# Bukti Unit Test`n`n- Waktu: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) (UTC)`n- Perintah: ``cd app; npm test```n`n``````text`n" + ($unit -replace '\x1b\[[0-9;]*m', '') + "`n``````")

Write-Host "`n=== 1. Uji fungsional ===" -ForegroundColor Cyan
& node tests/e2e/functional.mjs; $summary['Fungsional'] = $LASTEXITCODE

Write-Host "`n=== 2. Uji keamanan aplikasi & edge ===" -ForegroundColor Cyan
& node tests/e2e/security.mjs; $summary['Keamanan aplikasi'] = $LASTEXITCODE

Write-Host "`n=== 3. Uji keamanan infrastruktur ===" -ForegroundColor Cyan
& "$PSScriptRoot/test-security-infra.ps1" -StackName $StackName -Region $Region; $summary['Keamanan infra'] = if ($?) { 0 } else { 1 }

if (-not $SkipFailure) {
  Write-Host "`n(menunggu 60 dtk agar jendela rate limit dari uji keamanan habis)" -ForegroundColor DarkGray
  Start-Sleep -Seconds 60
  Write-Host "`n=== 4. Persistensi + kegagalan/pemulihan ===" -ForegroundColor Cyan
  & "$PSScriptRoot/test-failure-recovery.ps1" -StackName $StackName -Region $Region; $summary['Kegagalan/pemulihan'] = if ($?) { 0 } else { 1 }
}

Pop-Location
Write-Host "`n=== Ringkasan (0 = sukses) ===" -ForegroundColor Green
$summary.GetEnumerator() | ForEach-Object { '{0,-22} {1}' -f $_.Key, $_.Value }
