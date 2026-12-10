<#
.SYNOPSIS
  Menghapus SEMUA resource berbayar TemuBarang: mengosongkan bucket (termasuk semua versi objek),
  menghapus stack CloudFormation (ALB, NAT, EC2/ASG, RDS, CloudFront, dll.), lalu bucket artefak.
  Setelah selesai, script memverifikasi tidak ada resource tersisa.

.EXAMPLE
  ./scripts/cleanup.ps1            # minta konfirmasi
  ./scripts/cleanup.ps1 -Force     # tanpa konfirmasi
#>
[CmdletBinding()]
param(
  [string]$StackName = 'temubarang',
  [string]$Region = 'us-east-1',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$env:AWS_REGION = $Region
$env:AWS_DEFAULT_REGION = $Region
$env:AWS_PAGER = ''

function Clear-VersionedBucket([string]$Bucket) {
  & aws s3api head-bucket --bucket $Bucket 2>$null
  if ($LASTEXITCODE -ne 0) { Write-Host "    bucket $Bucket tidak ada, lewati"; return $false }
  Write-Host "    mengosongkan $Bucket (semua versi + delete marker)"
  while ($true) {
    $json = & aws s3api list-object-versions --bucket $Bucket --max-items 500 --output json
    $resp = $json | ConvertFrom-Json
    $objects = @()
    foreach ($v in @($resp.Versions) + @($resp.DeleteMarkers)) {
      if ($v -and $v.Key) { $objects += @{ Key = $v.Key; VersionId = $v.VersionId } }
    }
    if ($objects.Count -eq 0) { break }
    $payload = @{ Objects = $objects; Quiet = $true } | ConvertTo-Json -Depth 5 -Compress
    $tmp = New-TemporaryFile
    [IO.File]::WriteAllText($tmp.FullName, $payload)
    & aws s3api delete-objects --bucket $Bucket --delete "file://$($tmp.FullName)" | Out-Null
    Remove-Item $tmp
  }
  return $true
}

$account = & aws sts get-caller-identity --query Account --output text
if ($LASTEXITCODE -ne 0) { throw 'Kredensial AWS tidak valid / sesi Learner Lab berakhir' }
$artifactBucket = "$StackName-artifacts-$account-$Region"

if (-not $Force) {
  $answer = Read-Host "Hapus stack '$StackName' beserta RDS, S3, ALB, NAT, CloudFront di $Region? Ketik 'hapus'"
  if ($answer -ne 'hapus') { Write-Host 'Dibatalkan.'; exit 0 }
}

$stackExists = $true
$photoBucket = & aws cloudformation describe-stacks --stack-name $StackName `
  --query "Stacks[0].Outputs[?OutputKey=='PhotoBucketName'].OutputValue" --output text 2>$null
if ($LASTEXITCODE -ne 0) { $stackExists = $false }

Write-Host "==> 1/3 Mengosongkan bucket foto" -ForegroundColor Cyan
if ($stackExists -and $photoBucket -and $photoBucket -ne 'None') { Clear-VersionedBucket $photoBucket | Out-Null }

Write-Host "==> 2/3 Menghapus stack $StackName (CloudFront bisa 5-15 menit)" -ForegroundColor Cyan
if ($stackExists) {
  & aws cloudformation delete-stack --stack-name $StackName
  & aws cloudformation wait stack-delete-complete --stack-name $StackName
  if ($LASTEXITCODE -ne 0) {
    Write-Host "Penghapusan stack belum tuntas, cek event:" -ForegroundColor Red
    & aws cloudformation describe-stack-events --stack-name $StackName --max-items 10 `
      --query 'StackEvents[].[LogicalResourceId,ResourceStatus,ResourceStatusReason]' --output table
    exit 1
  }
} else { Write-Host '    stack tidak ditemukan, lewati' }

Write-Host "==> 3/3 Menghapus bucket artefak $artifactBucket" -ForegroundColor Cyan
if (Clear-VersionedBucket $artifactBucket) { & aws s3api delete-bucket --bucket $artifactBucket }
# Parameter SSM SecureString (hanya ada bila deploy memakai -SsmSecrets)
foreach ($p in @("/$StackName/db-password", "/$StackName/api-key")) {
  & aws ssm delete-parameter --name $p 2>$null
  if ($LASTEXITCODE -eq 0) { Write-Host "    parameter $p dihapus" }
}

Write-Host "==> Verifikasi sisa resource (seharusnya kosong)" -ForegroundColor Cyan
& aws ec2 describe-instances --filters "Name=tag:Project,Values=temubarang" "Name=instance-state-name,Values=pending,running,stopping,stopped" `
  --query 'Reservations[].Instances[].InstanceId' --output text
& aws rds describe-db-instances --query "DBInstances[?contains(DBInstanceIdentifier, '$StackName')].DBInstanceIdentifier" --output text
& aws elbv2 describe-load-balancers --query "LoadBalancers[?contains(LoadBalancerName, '$StackName')].LoadBalancerName" --output text
& aws ec2 describe-nat-gateways --filter "Name=state,Values=available,pending" --query 'NatGateways[].NatGatewayId' --output text
& aws cloudfront list-distributions --query "DistributionList.Items[?contains(Comment, '$StackName')].Id" --output text
Write-Host "Cleanup selesai." -ForegroundColor Green
