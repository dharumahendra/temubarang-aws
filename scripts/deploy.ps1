<#
.SYNOPSIS
  Build paket aplikasi, unggah ke S3, lalu deploy / update stack CloudFormation TemuBarang.

.EXAMPLE
  ./scripts/deploy.ps1                       # deploy default (NAT + CloudFront)
  ./scripts/deploy.ps1 -NoCloudFront -NoNat  # mode hemat (ALB publik, EC2 ber-IP publik)

  Prasyarat: AWS CLI v2, Node.js >= 20, kredensial Learner Lab di ~/.aws/credentials
  (AWS Details -> AWS CLI -> Show). Script TIDAK pernah menyimpan kredensial.
#>
[CmdletBinding()]
param(
  [string]$StackName = 'temubarang',
  [string]$Region = 'us-east-1',
  [switch]$NoCloudFront,
  [switch]$NoNat,
  [switch]$MultiAZ,
  [string]$AlarmEmail = '',
  [switch]$DisableRollback,
  # Opsional: URL paket aplikasi siap pakai (mis. aset GitHub Release). Bila diisi, langkah build + upload S3 dilewati.
  [string]$ArtifactUrl = '',
  # Untuk lab yang tidak mengizinkan Secrets Manager (mis. AWS Academy Sandbox): password DB & API key
  # dibangkitkan di sini (RNG kriptografis) dan disimpan sebagai SSM Parameter Store SecureString (KMS).
  [switch]$SsmSecrets,
  # Lab yang menolak rds:ModifyDBParameterGroup: pakai parameter group default (TLS dipaksa di sisi klien).
  [switch]$NoDbParamGroup
)

function New-RandomToken([int]$Length) {
  $chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'.ToCharArray()
  $bytes = New-Object byte[] ($Length * 2)
  [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  -join (0..($Length - 1) | ForEach-Object { $chars[(([int]$bytes[2 * $_] -shl 8) + $bytes[2 * $_ + 1]) % $chars.Length] })
}

$ErrorActionPreference = 'Stop'
$env:AWS_REGION = $Region
$env:AWS_DEFAULT_REGION = $Region
$env:AWS_PAGER = ''
$root = Split-Path -Parent $PSScriptRoot

function Invoke-Aws {
  $out = & aws @args
  if ($LASTEXITCODE -ne 0) { throw "aws $($args -join ' ') gagal (exit $LASTEXITCODE)" }
  return $out
}

Write-Host "==> Memeriksa identitas AWS" -ForegroundColor Cyan
$account = Invoke-Aws sts get-caller-identity --query Account --output text
Write-Host "    Account $account, region $Region"

$artifactBucket = ''; $artifactKey = ''
$sha = (git -C $root rev-parse --short HEAD 2>$null)
if (-not $sha) { $sha = 'nogit' }
if ($ArtifactUrl) {
  $version = "1.0.0-$sha-release"
  Write-Host "==> Memakai paket aplikasi dari $ArtifactUrl (build dilewati)" -ForegroundColor Cyan
} else {
# 1) Bucket artefak (di luar stack agar paket tersedia sebelum EC2 boot)
$artifactBucket = "$StackName-artifacts-$account-$Region"
& aws s3api head-bucket --bucket $artifactBucket 2>$null
if ($LASTEXITCODE -ne 0) {
  Write-Host "==> Membuat bucket artefak $artifactBucket" -ForegroundColor Cyan
  if ($Region -eq 'us-east-1') { Invoke-Aws s3api create-bucket --bucket $artifactBucket | Out-Null }
  else { Invoke-Aws s3api create-bucket --bucket $artifactBucket --create-bucket-configuration "LocationConstraint=$Region" | Out-Null }
  Invoke-Aws s3api put-public-access-block --bucket $artifactBucket --public-access-block-configuration `
    'BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true' | Out-Null
  $encFile = New-TemporaryFile
  [IO.File]::WriteAllText($encFile.FullName, '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}')
  Invoke-Aws s3api put-bucket-encryption --bucket $artifactBucket --server-side-encryption-configuration "file://$($encFile.FullName)" | Out-Null
  Remove-Item $encFile
}

# 2) Paket aplikasi: src + public + node_modules produksi -> tar.gz
$version = "1.0.0-$sha-$(Get-Date -Format 'yyyyMMddHHmmss')"
$stage = Join-Path ([IO.Path]::GetTempPath()) "temubarang-build-$PID"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Path $stage | Out-Null
Write-Host "==> Membangun paket aplikasi versi $version" -ForegroundColor Cyan
Copy-Item -Recurse (Join-Path $root 'app/src'), (Join-Path $root 'app/public') $stage
Copy-Item (Join-Path $root 'app/package.json'), (Join-Path $root 'app/package-lock.json') $stage
Push-Location $stage
try {
  & npm ci --omit=dev --no-audit --no-fund --loglevel=error
  if ($LASTEXITCODE -ne 0) { throw 'npm ci gagal' }
} finally { Pop-Location }
$tarball = Join-Path ([IO.Path]::GetTempPath()) "app-$version.tar.gz"
$tarExe = if ($IsWindows -or $env:OS -eq 'Windows_NT') { "$env:WINDIR\System32\tar.exe" } else { 'tar' }
& $tarExe -czf $tarball -C $stage .
if ($LASTEXITCODE -ne 0) { throw 'tar gagal' }
$artifactKey = "releases/app-$version.tar.gz"
Invoke-Aws s3 cp $tarball "s3://$artifactBucket/$artifactKey" --only-show-errors | Out-Null
Remove-Item -Recurse -Force $stage
Write-Host "    Terunggah ke s3://$artifactBucket/$artifactKey ($([math]::Round((Get-Item $tarball).Length/1MB,2)) MB)"
Remove-Item $tarball
}

# 3) Prefix list CloudFront (agar ALB hanya menerima trafik dari edge CloudFront)
$prefixList = ''
if (-not $NoCloudFront) {
  $prefixList = Invoke-Aws ec2 describe-managed-prefix-lists `
    --filters 'Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing' `
    --query 'PrefixLists[0].PrefixListId' --output text
  if ($prefixList -eq 'None') { $prefixList = '' }
  Write-Host "    CloudFront origin-facing prefix list: $prefixList"
}

# 4) Deploy stack
$params = @(
  "AppVersion=$version",
  "ArtifactUrl=$ArtifactUrl",
  "ArtifactBucket=$artifactBucket",
  "ArtifactKey=$artifactKey",
  "EnableCloudFront=$(if ($NoCloudFront) { 'false' } else { 'true' })",
  "EnableNatGateway=$(if ($NoNat) { 'false' } else { 'true' })",
  "DbMultiAZ=$(if ($MultiAZ) { 'true' } else { 'false' })",
  "CloudFrontPrefixListId=$prefixList"
)
if ($AlarmEmail) { $params += "AlarmEmail=$AlarmEmail" }
if ($NoDbParamGroup) { $params += 'DbRequireTls=false' }
if ($SsmSecrets) {
  $params += 'SecretStore=ssm'
  foreach ($p in @(@{ Name = "/$StackName/db-password"; Len = 32 }, @{ Name = "/$StackName/api-key"; Len = 40 })) {
    & aws ssm get-parameter --name $p.Name --query Parameter.Name --output text 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
      # Nilai lewat file sementara (bukan argumen) agar tidak muncul di daftar proses maupun pesan error/log.
      $tmp = [IO.Path]::GetTempFileName()
      try {
        [IO.File]::WriteAllText($tmp, (New-RandomToken $p.Len))
        & aws ssm put-parameter --name $p.Name --type SecureString --value "file://$tmp" `
          --description "TemuBarang $StackName (dibangkitkan deploy.ps1)" --tags 'Key=Project,Value=temubarang' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "aws ssm put-parameter $($p.Name) gagal (exit $LASTEXITCODE)" }
      } finally { Remove-Item -Force $tmp -ErrorAction SilentlyContinue }
      Write-Host "    SSM SecureString $($p.Name) dibuat (nilai acak, tidak ditampilkan)"
    }
  }
  & aws cloudformation describe-stacks --stack-name $StackName --query 'Stacks[0].StackStatus' --output text 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) {
    # Stack baru: nilai header origin acak. Pada update, parameter yang tidak disebut memakai nilai sebelumnya.
    $params += "OriginVerifyValue=$(New-RandomToken 48)"
  }
}

Write-Host "==> Deploy stack $StackName (pembuatan awal +-20 menit: RDS, NAT, CloudFront)" -ForegroundColor Cyan
$deployArgs = @('cloudformation', 'deploy', '--stack-name', $StackName,
  '--template-file', (Join-Path $root 'infra/cloudformation.yaml'),
  '--parameter-overrides') + $params + @('--tags', 'Project=temubarang', 'Owner=535960', '--no-fail-on-empty-changeset')
if ($DisableRollback) { $deployArgs += '--disable-rollback' }
& aws @deployArgs
if ($LASTEXITCODE -ne 0) {
  Write-Host "Deploy gagal. Event terakhir:" -ForegroundColor Red
  & aws cloudformation describe-stack-events --stack-name $StackName --max-items 15 `
    --query 'StackEvents[?contains(ResourceStatus, `FAILED`)].[LogicalResourceId,ResourceStatusReason]' --output table
  exit 1
}

# 5) Simpan output (file ini di-.gitignore)
$outputs = Invoke-Aws cloudformation describe-stacks --stack-name $StackName --query 'Stacks[0].Outputs' --output json | ConvertFrom-Json
$map = [ordered]@{}
foreach ($o in $outputs) { $map[$o.OutputKey] = $o.OutputValue }
$deployDir = Join-Path $root '.deploy'
New-Item -ItemType Directory -Force -Path $deployDir | Out-Null
$map | ConvertTo-Json | Out-File -Encoding utf8 (Join-Path $deployDir 'outputs.json')

Write-Host "==> Selesai" -ForegroundColor Green
$map.GetEnumerator() | ForEach-Object { '{0,-26} {1}' -f $_.Key, $_.Value }
Write-Host ""
Write-Host "Ambil API key (jangan di-commit):" -ForegroundColor Yellow
Write-Host "  aws secretsmanager get-secret-value --secret-id $($map.ApiKeySecretArn) --query SecretString --output text"
