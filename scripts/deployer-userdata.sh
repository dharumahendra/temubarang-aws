#!/bin/bash
# User data untuk EC2 "deployer" sementara (AL2023 + LabInstanceProfile), dipakai bila CloudShell /
# kredensial CLI lokal tidak tersedia. Memasang git, Node.js 22, PowerShell 7, meng-clone repo,
# lalu menjalankan scripts/sandbox-run.sh (deploy + seluruh pengujian, bukti diunggah ke S3).
# Pemakaian (user data EC2):
#   #!/bin/bash
#   curl -fsSL https://raw.githubusercontent.com/dharumahendra/temubarang-aws/main/scripts/deployer-userdata.sh | bash
exec > /var/log/deployer-setup.log 2>&1
set -x
export HOME=/root
dnf -y install git jq tar gzip python3 nodejs22 nodejs22-npm || dnf -y install git jq tar gzip python3 nodejs npm
for c in /usr/bin/node-22 /usr/bin/node22; do [ -x "$c" ] && ln -sf "$c" /usr/local/bin/node; done
for c in /usr/bin/npm-22 /usr/bin/npm22; do [ -x "$c" ] && ln -sf "$c" /usr/local/bin/npm; done
dnf -y install https://github.com/PowerShell/PowerShell/releases/download/v7.4.6/powershell-7.4.6-1.rh.x86_64.rpm
rm -rf /root/temubarang-aws
git clone https://github.com/dharumahendra/temubarang-aws.git /root/temubarang-aws
export PATH=/usr/local/bin:$PATH
node --version; pwsh --version; aws --version
touch /root/DEPLOYER_READY
nohup bash /root/temubarang-aws/scripts/sandbox-run.sh > /root/sandbox-run.log 2>&1 &
