#!/usr/bin/env bash
# sparkle-sign.sh — EdDSA-sign an update DMG for Sparkle and check the signature
# against the public key embedded in the app being shipped.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/sparkle-sign.sh <dmg> [--app PATH] [--no-verify]

Signs <dmg> with Sparkle's sign_update and prints, on stdout:
  ed_signature=<base64>
  length=<bytes>

Key source:
  local   the private key in the login Keychain (created by
          `scripts/release/sparkle-tool.sh generate_keys`)
  CI      --ed-key-file "$SPARKLE_PRIVATE_KEY_PATH" (used whenever CI=true or
          SPARKLE_PRIVATE_KEY_PATH is set)

The signature is then verified against SUPublicEDKey read from the built app
(default build/release/Graph.app), so a key mismatch fails here instead of on
every user's Mac. Refuses to continue if the signature is empty.

Options:
  --app PATH     app whose SUPublicEDKey must match (default: build/release/Graph.app)
  --no-verify    skip the public-key check (dry runs before the key exists)
  -h, --help     show this help
EOF
}

DMG=""
APP="$GRAPH_APP_PATH"
VERIFY=1
while (($#)); do
  case "$1" in
    --app) APP="${2:?--app needs a path}"; shift 2 ;;
    --no-verify) VERIFY=0; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) usage >&2; die "unknown option: $1" ;;
    *) [[ -z "$DMG" ]] || die "only one DMG may be given"; DMG="$1"; shift ;;
  esac
done
[[ -n "$DMG" ]] || { usage >&2; exit 1; }
[[ -f "$DMG" ]] || die "DMG not found: $DMG"
require_cmd python3 stat

key_args=()
if is_ci || [[ -n "${SPARKLE_PRIVATE_KEY_PATH:-}" ]]; then
  require_env SPARKLE_PRIVATE_KEY_PATH
  [[ -s "$SPARKLE_PRIVATE_KEY_PATH" ]] || die "SPARKLE_PRIVATE_KEY_PATH ($SPARKLE_PRIVATE_KEY_PATH) is missing or empty"
  key_args=(--ed-key-file "$SPARKLE_PRIVATE_KEY_PATH")
  log_info "signing $(basename "$DMG") with the EdDSA key file"
else
  log_info "signing $(basename "$DMG") with the EdDSA key from the login Keychain (macOS may ask for access)"
fi

output="$("$SCRIPT_DIR/sparkle-tool.sh" sign_update ${key_args[@]+"${key_args[@]}"} "$DMG")" ||
  die "sign_update failed — is the private key present? (local: scripts/release/sparkle-tool.sh generate_keys -p)"

signature="$(sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p' <<<"$output" | head -1)"
length="$(sed -nE 's/.*length="([0-9]+)".*/\1/p' <<<"$output" | head -1)"

if [[ -z "$signature" ]]; then
  die "EdDSA signature is empty — refusing to continue (an unsigned item is rejected by every client). sign_update said: $output"
fi
actual_size="$(file_size "$DMG")"
if [[ "$length" != "$actual_size" ]]; then
  die "sign_update length ($length) does not match the file size ($actual_size)"
fi

if ((VERIFY)); then
  [[ -d "$APP" ]] || die "app not found for key verification: $APP (pass --app, or --no-verify)"
  python3 -I "$GRAPH_APPCAST_PY" verify-signature --file "$DMG" --signature "$signature" --app "$APP" ||
    die "the DMG signature does not match SUPublicEDKey in $(basename "$APP") — wrong private key, or SPARKLE_PUBLIC_ED_KEY in the project is not the key pair's public half"
else
  log_warn "skipping SUPublicEDKey verification (--no-verify)"
fi

log_ok "EdDSA signature created (length $length)"
printf 'ed_signature=%s\n' "$signature"
printf 'length=%s\n' "$length"
