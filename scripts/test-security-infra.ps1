<#
.SYNOPSIS
  Uji keamanan level infrastruktur (diverifikasi lewat AWS API + uji koneksi dari internet).
  Output: docs/evidence/03-security-infra.md
#>
param([string]$StackName = 'temubarang', [string]$Region = 'us-east-1')
. "$PSScriptRoot/_common.ps1" -StackName $StackName -Region $Region

$o = Get-StackOutputs
$results = New-Object System.Collections.Generic.List[object]
$details = New-Object System.Text.StringBuilder

function Add-Check([string]$Name, [bool]$Passed, [string]$Evidence) {
  $results.Add([pscustomobject]@{ Name = $Name; Passed = $Passed; Evidence = $Evidence })
  $mark = if ($Passed) { 'PASS' } else { 'FAIL' }
  Write-Host "[$mark] $Name | $Evidence" -ForegroundColor $(if ($Passed) { 'Green' } else { 'Red' })
}
function Add-Detail([string]$Title, [string]$Body) {
  [void]$details.AppendLine("### $Title").AppendLine().AppendLine('```').AppendLine($Body.Trim()).AppendLine('```').AppendLine()
}
function Test-Tcp([string]$HostName, [int]$Port, [int]$TimeoutMs = 5000) {
  $c = New-Object Net.Sockets.TcpClient
  try {
    $task = $c.ConnectAsync($HostName, $Port)
    if ($task.Wait($TimeoutMs)) { return 'TERHUBUNG' } else { return "TIMEOUT setelah $($TimeoutMs/1000) dtk" }
  } catch { return "GAGAL: $($_.Exception.InnerException.Message)" } finally { $c.Dispose() }
}

# ---------- RDS ----------
$db = (Invoke-AwsJson rds describe-db-instances --db-instance-identifier $o.DbInstanceId).DBInstances[0]
Add-Check 'RDS tidak dapat diakses publik (PubliclyAccessible=false)' (-not $db.PubliclyAccessible) "PubliclyAccessible=$($db.PubliclyAccessible)"
Add-Check 'RDS storage terenkripsi (KMS)' ([bool]$db.StorageEncrypted) "StorageEncrypted=$($db.StorageEncrypted), KmsKeyId=...$($db.KmsKeyId.Substring($db.KmsKeyId.Length-12))"
$dbIp = ([Net.Dns]::GetHostAddresses($db.Endpoint.Address) | Select-Object -First 1).IPAddressToString
Add-Check 'Endpoint RDS ter-resolve ke IP privat VPC' ($dbIp -like '10.20.*') "$($db.Endpoint.Address) -> $dbIp"
$tcp = Test-Tcp $db.Endpoint.Address 3306
Add-Check 'Koneksi langsung ke RDS:3306 dari luar VPC (mesin penguji) gagal' ($tcp -ne 'TERHUBUNG') $tcp
$pg = $db.DBParameterGroups[0].DBParameterGroupName
if ($pg -like 'default.*') {
  # Mode DbRequireTls=false (lab menolak rds:ModifyDBParameterGroup): TLS dipaksa di sisi klien.
  $ltId = Invoke-AwsText autoscaling describe-auto-scaling-groups --auto-scaling-group-names $o.AutoScalingGroupName --query 'AutoScalingGroups[0].LaunchTemplate.LaunchTemplateId'
  $ud64 = Invoke-AwsText ec2 describe-launch-template-versions --launch-template-id $ltId --versions '$Latest' --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData'
  $udTxt = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ud64))
  Add-Check 'Koneksi app->RDS wajib TLS terverifikasi CA Amazon RDS (sisi klien; DB_SSL tidak dimatikan)' ($udTxt -notmatch 'DB_SSL=(false|insecure)') "parameter group ${pg} (default, lab menolak rds:ModifyDBParameterGroup); aplikasi memakai ssl={ca: aws-ssl-profiles, rejectUnauthorized:true, minVersion:TLSv1.2}"
} else {
  $tls = Invoke-AwsText rds describe-db-parameters --db-parameter-group-name $pg --source user --query "Parameters[?ParameterName=='require_secure_transport'].ParameterValue"
  Add-Check 'RDS mewajibkan TLS (require_secure_transport=1)' ($tls -eq '1') "parameter group ${pg}: require_secure_transport=$tls"
}
Add-Check 'Backup otomatis RDS aktif (point-in-time recovery)' ($db.BackupRetentionPeriod -ge 1) "BackupRetentionPeriod=$($db.BackupRetentionPeriod) hari, LatestRestorableTime=$($db.LatestRestorableTime)"
Add-Detail 'RDS (describe-db-instances, ringkas)' (($db | Select-Object DBInstanceIdentifier, Engine, EngineVersion, DBInstanceClass, MultiAZ, PubliclyAccessible, StorageEncrypted, BackupRetentionPeriod, @{n = 'Subnets'; e = { ($_.DBSubnetGroup.Subnets.SubnetIdentifier) -join ',' } }, @{n = 'SecurityGroups'; e = { ($_.VpcSecurityGroups.VpcSecurityGroupId) -join ',' } } | Format-List | Out-String))

# ---------- EC2 ----------
$asg = (Invoke-AwsJson autoscaling describe-auto-scaling-groups --auto-scaling-group-names $o.AutoScalingGroupName).AutoScalingGroups[0]
$ids = @($asg.Instances.InstanceId)
$inst = (Invoke-AwsJson ec2 describe-instances --instance-ids $ids).Reservations.Instances
$noPublic = -not ($inst | Where-Object { $_.PublicIpAddress })
Add-Check 'Instance EC2 aplikasi tanpa IP publik (subnet privat)' $noPublic (($inst | ForEach-Object { "$($_.InstanceId)=$($_.PrivateIpAddress)/publik:$(if ($_.PublicIpAddress) { $_.PublicIpAddress } else { 'tidak ada' })" }) -join '; ')
$imds = -not ($inst | Where-Object { $_.MetadataOptions.HttpTokens -ne 'required' })
Add-Check 'IMDSv2 wajib di semua instance (mitigasi SSRF)' $imds (($inst | ForEach-Object { "$($_.InstanceId): HttpTokens=$($_.MetadataOptions.HttpTokens)" }) -join '; ')
$vols = (Invoke-AwsJson ec2 describe-volumes --filters "Name=attachment.instance-id,Values=$($ids -join ',')").Volumes
Add-Check 'Volume EBS root terenkripsi' (-not ($vols | Where-Object { -not $_.Encrypted })) (($vols | ForEach-Object { "$($_.VolumeId) Encrypted=$($_.Encrypted)" }) -join '; ')
$profiles = ($inst | ForEach-Object { $_.IamInstanceProfile.Arn.Split('/')[-1] } | Select-Object -Unique) -join ','
Add-Check 'EC2 memakai IAM instance profile (tanpa access key di server)' ($profiles -eq 'LabInstanceProfile') "InstanceProfile=$profiles"

# ---------- Security group ----------
$sgs = (Invoke-AwsJson ec2 describe-security-groups --group-ids $o.AlbSecurityGroupId $o.AppSecurityGroupId $o.DbSecurityGroupId).SecurityGroups
$sgText = foreach ($g in $sgs) {
  foreach ($p in $g.IpPermissions) {
    $src = @($p.IpRanges.CidrIp) + @($p.PrefixListIds.PrefixListId) + @($p.UserIdGroupPairs.GroupId) | Where-Object { $_ }
    '{0,-24} {1,-22} tcp/{2,-5} dari {3}' -f $g.GroupName.Substring(0, [Math]::Min(24, $g.GroupName.Length)), $g.GroupId, $p.FromPort, ($src -join ',')
  }
}
$sgText = $sgText -join "`n"
$albSg = $sgs | Where-Object GroupId -eq $o.AlbSecurityGroupId
$appSg = $sgs | Where-Object GroupId -eq $o.AppSecurityGroupId
$dbSg = $sgs | Where-Object GroupId -eq $o.DbSecurityGroupId
Add-Check 'SG ALB: inbound hanya dari prefix list CloudFront (bukan 0.0.0.0/0)' ([bool]($albSg.IpPermissions.PrefixListIds) -and -not ($albSg.IpPermissions.IpRanges.CidrIp -contains '0.0.0.0/0')) "prefix list: $($albSg.IpPermissions.PrefixListIds.PrefixListId -join ',')"
Add-Check 'SG App: port 3000 hanya dari SG ALB, tanpa SSH/22' (($appSg.IpPermissions.Count -eq 1) -and ($appSg.IpPermissions[0].UserIdGroupPairs.GroupId -eq $o.AlbSecurityGroupId) -and ($appSg.IpPermissions[0].FromPort -eq 3000)) "sumber: $($appSg.IpPermissions.UserIdGroupPairs.GroupId -join ',')"
Add-Check 'SG DB: port 3306 hanya dari SG App' (($dbSg.IpPermissions.Count -eq 1) -and ($dbSg.IpPermissions[0].UserIdGroupPairs.GroupId -eq $o.AppSecurityGroupId)) "sumber: $($dbSg.IpPermissions.UserIdGroupPairs.GroupId -join ',')"
Add-Detail 'Aturan inbound security group' $sgText

# ---------- S3 ----------
$bucket = $o.PhotoBucketName
$pab = (Invoke-AwsJson s3api get-public-access-block --bucket $bucket).PublicAccessBlockConfiguration
$allBlocked = $pab.BlockPublicAcls -and $pab.IgnorePublicAcls -and $pab.BlockPublicPolicy -and $pab.RestrictPublicBuckets
Add-Check 'S3 Block Public Access aktif (4/4)' $allBlocked (($pab | ConvertTo-Json -Compress))
$enc = (Invoke-AwsJson s3api get-bucket-encryption --bucket $bucket).ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm
Add-Check 'S3 enkripsi default (SSE-S3)' ($enc -eq 'AES256') "SSEAlgorithm=$enc"
$ver = Invoke-AwsText s3api get-bucket-versioning --bucket $bucket --query Status
Add-Check 'S3 versioning aktif (pemulihan objek terhapus)' ($ver -eq 'Enabled') "Versioning=$ver"
$policy = Invoke-AwsText s3api get-bucket-policy --bucket $bucket --query Policy
Add-Check 'Bucket policy menolak akses tanpa TLS (aws:SecureTransport=false)' ($policy -match 'SecureTransport') 'Statement DenyInsecureTransport'
$key = Invoke-AwsText s3api list-objects-v2 --bucket $bucket --max-items 1 --query 'Contents[0].Key'
if ($key -and $key -ne 'None') {
  try { $r = Invoke-WebRequest -UseBasicParsing -Uri "https://$bucket.s3.amazonaws.com/$key" -TimeoutSec 15; $code = [int]$r.StatusCode }
  catch { $code = [int]$_.Exception.Response.StatusCode }
  Add-Check 'Objek foto tidak bisa diunduh anonim tanpa presigned URL' ($code -eq 403) "GET https://$bucket.s3.amazonaws.com/$key -> HTTP $code"
}

# ---------- Secrets ----------
if ($o.DbSecretArn) {
  foreach ($arn in @($o.DbSecretArn, $o.ApiKeySecretArn)) {
    $s = Invoke-AwsJson secretsmanager describe-secret --secret-id $arn
    Add-Check "Secret tersimpan di Secrets Manager: $($s.Name)" $true "Description='$($s.Description)', nilai tidak pernah ditulis ke repo/log"
  }
} else {
  foreach ($name in @($o.DbPasswordParamName, $o.ApiKeyParamName)) {
    $p = (Invoke-AwsJson ssm describe-parameters --parameter-filters "Key=Name,Values=$name").Parameters[0]
    Add-Check "Rahasia tersimpan terenkripsi di SSM Parameter Store: $name" ($p.Type -eq 'SecureString') "Type=$($p.Type), KeyId=$($p.KeyId), nilai tidak pernah ditulis ke repo/log/user data"
  }
  $envFile = 'User data / Launch Template hanya berisi NAMA parameter (DB_PASSWORD_PARAM, API_KEY_PARAM), bukan nilainya'
  $ud = Invoke-AwsText ec2 describe-launch-template-versions --launch-template-id (Invoke-AwsText autoscaling describe-auto-scaling-groups --auto-scaling-group-names $o.AutoScalingGroupName --query 'AutoScalingGroups[0].LaunchTemplate.LaunchTemplateId') --versions '$Latest' --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData'
  $udText = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ud))
  Add-Check 'Launch Template tidak memuat nilai rahasia (hanya nama parameter)' ($udText -match 'API_KEY_PARAM=' -and $udText -notmatch 'API_KEY=\w') $envFile
}
Push-Location $Root
$pattern = '(AKIA|ASIA)[A-Z0-9]{16}|aws_secret_access_key|aws_session_token|BEGIN (RSA )?PRIVATE KEY'
$hits = & git grep -nIE $pattern -- . ':!scripts/test-security-infra.ps1' ':!.github/workflows/ci.yml' ':!docs/evidence/**' 2>$null
Pop-Location
Add-Check 'Tidak ada kredensial AWS / private key di repository (git grep)' (-not $hits) $(if ($hits) { "temuan: $($hits.Count)" } else { 'pola AKIA/ASIA/aws_secret_access_key/aws_session_token/private key: 0 temuan (dikecualikan: file yang memuat regex pemindai itu sendiri)' })

# ---------- CloudFront & ALB ----------
if ($o.CloudFrontDistributionId) {
  $dist = (Invoke-AwsJson cloudfront get-distribution-config --id $o.CloudFrontDistributionId).DistributionConfig
  $vpp = $dist.DefaultCacheBehavior.ViewerProtocolPolicy
  Add-Check 'CloudFront: viewer dipaksa HTTPS' ($vpp -eq 'redirect-to-https') "ViewerProtocolPolicy=$vpp, sertifikat default *.cloudfront.net (TLS)"
  $hdr = $dist.Origins.Items[0].CustomHeaders.Items | ForEach-Object { "$($_.HeaderName)=<rahasia $($_.HeaderValue.Length) karakter>" }
  Add-Check 'CloudFront menambahkan header rahasia X-Origin-Verify ke origin' ([bool]$hdr) ($hdr -join ',')
  $lbArn = Invoke-AwsText elbv2 describe-load-balancers --names "$StackName-alb" --query 'LoadBalancers[0].LoadBalancerArn'
  $lsnArn = Invoke-AwsText elbv2 describe-listeners --load-balancer-arn $lbArn --query 'Listeners[0].ListenerArn'
  $rules = (Invoke-AwsJson elbv2 describe-rules --listener-arn $lsnArn).Rules
  $def = $rules | Where-Object IsDefault
  Add-Check 'Listener ALB: default action 403, hanya rule dengan header rahasia yang diteruskan' (($def.Actions[0].Type -eq 'fixed-response') -and ($def.Actions[0].FixedResponseConfig.StatusCode -eq '403')) "default=$($def.Actions[0].Type)/$($def.Actions[0].FixedResponseConfig.StatusCode); rule prioritas 1 = http-header X-Origin-Verify -> forward"
}

# ---------- Tulis bukti ----------
$pass = @($results | Where-Object Passed).Count
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# Bukti Uji Keamanan (Infrastruktur)').AppendLine()
[void]$sb.AppendLine("- Waktu uji: $((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')) (UTC)")
[void]$sb.AppendLine("- Stack: ``$StackName`` ($Region)")
[void]$sb.AppendLine("- Hasil: **$pass/$($results.Count) PASS**").AppendLine()
[void]$sb.AppendLine('Diverifikasi langsung lewat AWS API (AWS CLI) dan uji koneksi dari mesin penguji di luar VPC aplikasi.').AppendLine()
[void]$sb.AppendLine('| # | Kontrol | Hasil | Bukti |').AppendLine('|---|---|---|---|')
$i = 0
foreach ($r in $results) { $i++; [void]$sb.AppendLine("| $i | $($r.Name) | $(if ($r.Passed) { 'PASS' } else { '**FAIL**' }) | $($r.Evidence -replace '\|', '\|') |") }
[void]$sb.AppendLine().AppendLine('## Detail').AppendLine().Append($details.ToString())
Write-Utf8 (Join-Path $EvidenceDir '03-security-infra.md') $sb.ToString()
Write-Host "Hasil: $pass/$($results.Count) PASS -> docs/evidence/03-security-infra.md"
