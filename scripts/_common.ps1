# Helper bersama untuk script pengujian. Di-dot-source: . "$PSScriptRoot/_common.ps1"
param([string]$StackName = 'temubarang', [string]$Region = 'us-east-1')

$ErrorActionPreference = 'Stop'
$env:AWS_REGION = $Region
$env:AWS_DEFAULT_REGION = $Region
$env:AWS_PAGER = ''
$Root = Split-Path -Parent $PSScriptRoot
$EvidenceDir = Join-Path $Root 'docs/evidence'
$RawDir = Join-Path $EvidenceDir 'raw'
New-Item -ItemType Directory -Force -Path $RawDir | Out-Null

function Invoke-AwsJson {
  $out = & aws @args --output json
  if ($LASTEXITCODE -ne 0) { throw "aws $($args -join ' ') gagal" }
  return ($out -join "`n") | ConvertFrom-Json
}

function Invoke-AwsText {
  $out = & aws @args --output text
  if ($LASTEXITCODE -ne 0) { throw "aws $($args -join ' ') gagal" }
  return ($out -join "`n").Trim()
}

function Get-StackOutputs {
  $outs = Invoke-AwsJson cloudformation describe-stacks --stack-name $StackName --query 'Stacks[0].Outputs'
  $map = @{}
  foreach ($o in $outs) { $map[$o.OutputKey] = $o.OutputValue }
  return [pscustomobject]$map
}

# Menyiapkan env BASE_URL / API_KEY / ALB_DNS untuk proses node (API key hanya di memori proses).
function Initialize-TestEnv($Outputs) {
  $env:BASE_URL = $Outputs.AppUrl
  $env:ALB_DNS = $Outputs.AlbDnsName
  if ($Outputs.ApiKeySecretArn) {
    $secret = Invoke-AwsText secretsmanager get-secret-value --secret-id $Outputs.ApiKeySecretArn --query SecretString
    $env:API_KEY = ($secret | ConvertFrom-Json).apiKey
    $src = 'Secrets Manager'
  } else {
    $env:API_KEY = Invoke-AwsText ssm get-parameter --name $Outputs.ApiKeyParamName --with-decryption --query Parameter.Value
    $src = 'SSM SecureString'
  }
  Write-Host "Target: $($env:BASE_URL)  (API key dimuat dari $src, ****$($env:API_KEY.Substring($env:API_KEY.Length - 4)))"
}

function Add-TestEvent([string]$File, [string]$Message) {
  $line = @{ t = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); msg = $Message } | ConvertTo-Json -Compress
  [IO.File]::AppendAllText($File, $line + "`n")
  Write-Host ("  [{0:HH:mm:ss}] {1}" -f (Get-Date), $Message) -ForegroundColor DarkCyan
}

function Start-AvailabilityMonitor([string]$Name, [string]$Path = '/api/items?limit=1', [string]$HealthPath = '') {
  $out = "docs/evidence/raw/$Name.jsonl"
  $stop = "docs/evidence/raw/$Name.stop"
  Remove-Item (Join-Path $Root $stop) -ErrorAction SilentlyContinue
  $argList = @('tests/e2e/monitor.mjs', '--path', $Path, '--interval', '500', '--out', $out, '--stop-file', $stop)
  if ($HealthPath) { $argList += @('--health-path', $HealthPath) }
  $p = Start-Process node -ArgumentList $argList -WorkingDirectory $Root -PassThru -NoNewWindow `
    -RedirectStandardOutput (Join-Path $RawDir "$Name.monitor.out") -RedirectStandardError (Join-Path $RawDir "$Name.monitor.err")
  return [pscustomobject]@{ Name = $Name; Proc = $p; Out = $out; Stop = (Join-Path $Root $stop); Path = $Path }
}

function Stop-AvailabilityMonitor($Monitor) {
  New-Item -ItemType File -Path $Monitor.Stop -Force | Out-Null
  $Monitor.Proc.WaitForExit(20000) | Out-Null
  Remove-Item $Monitor.Stop -ErrorAction SilentlyContinue
}

function Get-TargetHealthMap($Outputs) {
  $res = Invoke-AwsJson elbv2 describe-target-health --target-group-arn $Outputs.TargetGroupArn
  $map = @{}
  foreach ($t in $res.TargetHealthDescriptions) { $map[$t.Target.Id] = $t.TargetHealth.State }
  return $map
}

function Get-AsgInstanceMap($Outputs) {
  $res = Invoke-AwsJson autoscaling describe-auto-scaling-groups --auto-scaling-group-names $Outputs.AutoScalingGroupName
  $map = @{}
  foreach ($i in $res.AutoScalingGroups[0].Instances) { $map[$i.InstanceId] = "$($i.LifecycleState)/$($i.HealthStatus) $($i.AvailabilityZone)" }
  return $map
}

# Mencatat setiap perubahan status target ALB & instance ASG sampai kondisi pulih (N target healthy).
function Watch-Recovery($Outputs, [string]$EventsFile, [int]$Desired = 2, [int]$TimeoutSec = 900, [string[]]$MustBeGone = @(), [int]$MinSeconds = 0) {
  $prevT = @{}; $prevA = @{}
  $sw = [Diagnostics.Stopwatch]::StartNew()
  while ($sw.Elapsed.TotalSeconds -lt $TimeoutSec) {
    $tm = Get-TargetHealthMap $Outputs
    $am = Get-AsgInstanceMap $Outputs
    foreach ($k in $tm.Keys) { if ($prevT[$k] -ne $tm[$k]) { Add-TestEvent $EventsFile "Target ALB $k -> $($tm[$k])" } }
    foreach ($k in $prevT.Keys) { if (-not $tm.ContainsKey($k)) { Add-TestEvent $EventsFile "Target ALB $k -> dikeluarkan dari target group" } }
    foreach ($k in $am.Keys) { if ($prevA[$k] -ne $am[$k]) { Add-TestEvent $EventsFile "ASG instance $k -> $($am[$k])" } }
    foreach ($k in $prevA.Keys) { if (-not $am.ContainsKey($k)) { Add-TestEvent $EventsFile "ASG instance $k -> keluar dari grup" } }
    $prevT = $tm; $prevA = $am
    $healthy = @($tm.GetEnumerator() | Where-Object { $_.Value -eq 'healthy' }).Count
    $gone = -not ($MustBeGone | Where-Object { $tm.ContainsKey($_) -or $am.ContainsKey($_) })
    if ($healthy -ge $Desired -and $gone -and $sw.Elapsed.TotalSeconds -ge $MinSeconds) {
      Add-TestEvent $EventsFile "PULIH: $healthy target healthy (waktu sejak mulai pantau: $([int]$sw.Elapsed.TotalSeconds) dtk)"
      return [int]$sw.Elapsed.TotalSeconds
    }
    Start-Sleep -Seconds 5
  }
  Add-TestEvent $EventsFile "BATAS WAKTU: belum pulih setelah $TimeoutSec dtk"
  return -1
}

function Write-Utf8([string]$Path, [string]$Content) {
  [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}
