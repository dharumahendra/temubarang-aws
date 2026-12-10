#!/bin/bash
# User data untuk EC2 "deployer" sementara (AL2023 + LabInstanceProfile) yang dipakai bila
# CloudShell tidak tersedia: memasang git, Node.js 22, PowerShell 7, lalu meng-clone repo ke /root.
# Akses lewat Systems Manager Session Manager (tanpa SSH / key pair).
exec > /var/log/deployer-setup.log 2>&1
set -x
dnf -y install git jq tar gzip nodejs22 nodejs22-npm || dnf -y install git jq nodejs npm
for c in /usr/bin/node-22 /usr/bin/node22; do [ -x "$c" ] && ln -sf "$c" /usr/local/bin/node; done
for c in /usr/bin/npm-22 /usr/bin/npm22; do [ -x "$c" ] && ln -sf "$c" /usr/local/bin/npm; done
dnf -y install https://github.com/PowerShell/PowerShell/releases/download/v7.4.6/powershell-7.4.6-1.rh.x86_64.rpm
git clone https://github.com/dharumahendra/temubarang-aws.git /root/temubarang-aws
node --version; pwsh --version; aws --version
touch /root/DEPLOYER_READY
