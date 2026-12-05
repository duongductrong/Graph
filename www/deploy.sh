#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-0ef687a251b4a6a94708e37ad8c7e2ca}"

command -v wrangler >/dev/null 2>&1 || { echo "Error: wrangler not found in PATH" >&2; exit 1; }
command -v bun >/dev/null 2>&1 || { echo "Error: bun not found in PATH" >&2; exit 1; }

if ! wrangler whoami >/dev/null 2>&1; then
  echo "Error: Not logged in to Cloudflare. Run 'wrangler login' first." >&2
  exit 1
fi

bun run build
CLOUDFLARE_ACCOUNT_ID="$ACCOUNT_ID" wrangler deploy "$@"
