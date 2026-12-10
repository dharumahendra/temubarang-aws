#!/usr/bin/env bash
# Menyiapkan terminal AWS Academy Sandbox / CloudShell (Linux x64) untuk menjalankan
# scripts/*.ps1 dan tests/e2e/*.mjs: memasang Node.js 22 dan PowerShell 7 secara
# portabel di ~/.tb-tools (tanpa sudo) bila belum tersedia.
#
#   source scripts/sandbox-setup.sh
set -e
TOOLS="$HOME/.tb-tools"
mkdir -p "$TOOLS"

if ! command -v node >/dev/null 2>&1 || [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 20 ]; then
  if [ ! -x "$TOOLS/node/bin/node" ]; then
    echo "==> Memasang Node.js 22 (portabel)"
    curl -fsSL https://nodejs.org/dist/v22.12.0/node-v22.12.0-linux-x64.tar.xz -o /tmp/node.tar.xz
    mkdir -p "$TOOLS/node" && tar -xJf /tmp/node.tar.xz -C "$TOOLS/node" --strip-components=1 && rm -f /tmp/node.tar.xz
  fi
  export PATH="$TOOLS/node/bin:$PATH"
fi

if ! command -v pwsh >/dev/null 2>&1; then
  if [ ! -x "$TOOLS/pwsh/pwsh" ]; then
    echo "==> Memasang PowerShell 7 (portabel)"
    curl -fsSL https://github.com/PowerShell/PowerShell/releases/download/v7.4.6/powershell-7.4.6-linux-x64.tar.gz -o /tmp/pwsh.tar.gz
    mkdir -p "$TOOLS/pwsh" && tar -xzf /tmp/pwsh.tar.gz -C "$TOOLS/pwsh" && chmod +x "$TOOLS/pwsh/pwsh" && rm -f /tmp/pwsh.tar.gz
  fi
  export PATH="$TOOLS/pwsh:$PATH"
fi

export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
echo "node $(node -v) | pwsh $(pwsh -NoProfile -c '$PSVersionTable.PSVersion.ToString()') | $(aws --version 2>&1 | cut -d' ' -f1)"
set +e
