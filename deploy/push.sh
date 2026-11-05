#!/usr/bin/env bash
# Run ON THE MAC from the repository root: copies the code the server builds from.
# Server secrets (deploy/.env) and local files (.env, node_modules, dist) are never sent.
set -euo pipefail
cd "$(dirname "$0")/.."
SERVER=${SERVER:-root@89.126.206.35}
KEY=${KEY:-$HOME/.ssh/id_ed25519_jazu}
rsync -az --delete \
  --exclude '.env' --exclude '.env.*' --exclude 'node_modules' --exclude 'dist' --exclude '.local' --exclude '.DS_Store' \
  -e "ssh -i $KEY" \
  backend web deploy "$SERVER:/opt/jazu/app/"
echo "Copied. On the server: cd /opt/jazu/app/deploy && docker compose up -d --build"
