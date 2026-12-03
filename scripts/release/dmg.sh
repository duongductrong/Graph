#!/usr/bin/env bash
# dmg.sh — package the signed app into build/release/Graph-<version>.dmg, sign, notarize, staple.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/dmg.sh --version V [--app PATH] [--no-notarize]

create-dmg (volume "Graph", app + /Applications drop link) -> codesign the DMG ->
xcrun notarytool submit --wait -> stapler staple + validate (with retries) ->
spctl assessment of the DMG and of the app inside it.
Output: build/release/Graph-<version>.dmg (path printed on stdout as dmg=…)

Notary authentication:
  App Store Connect API key when ASC_API_KEY_PATH, ASC_API_KEY_ID and
  ASC_API_ISSUER_ID are set (CI); otherwise the keychain profile
  "${GRAPH_NOTARY_PROFILE:-lensformac-notary}" created with
    xcrun notarytool store-credentials lensformac-notary

On CI (CI=true) outbound UDP 443 is blocked with pfctl before stapling so
stapler falls back from QUIC to TCP (actions/runner-images#14924).

Options:
  --version V      marketing version, used in the file name (required)
  --app PATH       signed app (default: build/release/Graph.app)
  --no-notarize    create and sign the DMG only (dry runs; never publish this)
  -h, --help       show this help

Environment: GRAPH_SIGN_IDENTITY, GRAPH_NOTARY_PROFILE, ASC_API_KEY_PATH/_ID,
ASC_API_ISSUER_ID, GRAPH_DMG_SKIP_FINDER=1 (skip the Finder window layout).
EOF
}

VERSION=""
APP="$GRAPH_APP_PATH"
NOTARIZE=1
while (($#)); do
  case "$1" in
    --version) VERSION="${2:?}"; shift 2 ;;
    --app) APP="${2:?}"; shift 2 ;;
    --no-notarize) NOTARIZE=0; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done
[[ -n "$VERSION" ]] || { usage >&2; die "--version is required"; }
[[ -d "$APP" ]] || die "app not found: $APP (run scripts/release/build.sh first)"

load_env_release
require_cmd create-dmg codesign xcrun hdiutil spctl ditto python3

DMG="$GRAPH_BUILD_DIR/$GRAPH_DMG_PREFIX-$VERSION.dmg"
STAGING="$GRAPH_BUILD_DIR/dmg-staging"
LOG_DIR="$GRAPH_BUILD_DIR/logs"
mkdir -p "$LOG_DIR"

SIGN_SHA="$(resolve_sign_identity)"

# --- create --------------------------------------------------------------------

log_step "Creating $(basename "$DMG")"
rm -rf "$STAGING" "$DMG"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/$(basename "$APP")"

create_dmg_args=(
  --volname "$GRAPH_DMG_VOLNAME"
  --window-size 540 380
  --icon-size 112
  --icon "$(basename "$APP")" 140 170
  --app-drop-link 400 170
  --hide-extension "$(basename "$APP")"
  --no-internet-enable
  --format ULFO
)
# The Finder layout step uses AppleScript and needs a GUI session. GitHub's macOS
# runners have one; set GRAPH_DMG_SKIP_FINDER=1 for headless machines.
if [[ "${GRAPH_DMG_SKIP_FINDER:-0}" == "1" ]]; then
  create_dmg_args+=(--skip-jenkins)
fi
if ! create-dmg "${create_dmg_args[@]}" "$DMG" "$STAGING" >"$LOG_DIR/create-dmg.log" 2>&1; then
  tail -40 "$LOG_DIR/create-dmg.log" >&2
  die "create-dmg failed (log: build/release/logs/create-dmg.log)"
fi
rm -rf "$STAGING"
[[ -f "$DMG" ]] || die "create-dmg produced no file"
log_ok "created ${DMG#"$GRAPH_REPO_ROOT"/} ($(file_size "$DMG") bytes)"

log_step "Signing DMG"
TIMESTAMP=--timestamp
if [[ "$SIGN_SHA" == "-" ]]; then
  ((NOTARIZE == 0)) || die "an ad-hoc signed DMG cannot be notarized (pass --no-notarize)"
  TIMESTAMP=--timestamp=none
fi
codesign --force --sign "$SIGN_SHA" "$TIMESTAMP" "$DMG" || die "codesign failed for the DMG"
codesign --verify --strict --verbose=2 "$DMG" || die "DMG signature does not verify"

if ((NOTARIZE == 0)); then
  log_warn "notarization skipped (--no-notarize): this DMG must not be published"
  log_step_end
  printf 'dmg=%s\n' "$DMG"
  exit 0
fi

# --- notarize --------------------------------------------------------------------

notary_auth=()
if [[ -n "${ASC_API_KEY_PATH:-}" || -n "${ASC_API_KEY_ID:-}" || -n "${ASC_API_ISSUER_ID:-}" ]]; then
  require_env ASC_API_KEY_PATH ASC_API_KEY_ID ASC_API_ISSUER_ID
  [[ -s "$ASC_API_KEY_PATH" ]] || die "ASC_API_KEY_PATH ($ASC_API_KEY_PATH) is missing or empty"
  notary_auth=(--key "$ASC_API_KEY_PATH" --key-id "$ASC_API_KEY_ID" --issuer "$ASC_API_ISSUER_ID")
  log_info "notary auth: App Store Connect API key $ASC_API_KEY_ID"
elif is_ci; then
  die "CI needs ASC_API_KEY_PATH, ASC_API_KEY_ID and ASC_API_ISSUER_ID for notarization"
else
  notary_auth=(--keychain-profile "${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE}")
  log_info "notary auth: keychain profile ${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE}"
fi

log_step "Notarizing (this usually takes a few minutes)"
submit_json="$LOG_DIR/notary-submit.json"
set +e
xcrun notarytool submit "$DMG" "${notary_auth[@]}" --wait --timeout 30m --output-format json \
  >"$submit_json" 2>"$LOG_DIR/notary-submit.err"
submit_rc=$?
set -e

read_json_field() { # read_json_field FILE KEY
  python3 -I -c '
import json, sys
try:
    print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))
except Exception:
    print("")
' "$1" "$2"
}
submission_id="$(read_json_field "$submit_json" id)"
status="$(read_json_field "$submit_json" status)"
if [[ -z "$submission_id" ]]; then
  submission_id="$(grep -hoE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' \
    "$submit_json" "$LOG_DIR/notary-submit.err" 2>/dev/null | head -1 || true)"
fi
log_info "submission ${submission_id:-?}: status ${status:-unknown} (exit $submit_rc)"

if [[ "$submit_rc" != 0 || "$status" != "Accepted" ]]; then
  cat "$LOG_DIR/notary-submit.err" >&2 || true
  if [[ -n "$submission_id" ]]; then
    log_error "notarization failed; Apple's log for $submission_id:"
    if xcrun notarytool log "$submission_id" "${notary_auth[@]}" "$LOG_DIR/notary-log.json" >/dev/null 2>&1; then
      cat "$LOG_DIR/notary-log.json" >&2
    else
      log_warn "could not fetch the notarization log"
    fi
  fi
  die "notarization did not succeed (status: ${status:-unknown})"
fi
log_ok "notarization accepted"

# --- staple ----------------------------------------------------------------------

if is_ci; then
  # stapler talks to CloudKit over HTTP/3; GitHub's macOS runners drop that UDP
  # path (error 68 / NSURLErrorDomain -1005). Block outbound UDP 443 so it falls
  # back to TCP. Ephemeral runner only — never do this on a workstation.
  log_info "CI: blocking outbound UDP 443 for stapler (QUIC -> TCP fallback)"
  echo "block return out quick proto udp from any to any port 443" | sudo pfctl -f - 2>/dev/null || true
  sudo pfctl -E 2>/dev/null || true
fi

retry_stapler() {
  local action="$1" attempt max=5
  for ((attempt = 1; attempt <= max; attempt++)); do
    if xcrun stapler "$action" "$DMG"; then
      return 0
    fi
    if ((attempt == max)); then
      die "stapler $action failed after $max attempts"
    fi
    log_warn "stapler $action attempt $attempt failed, retrying in $((attempt * 15))s"
    sleep $((attempt * 15))
  done
}

log_step "Stapling"
retry_stapler staple
retry_stapler validate

# --- Gatekeeper -----------------------------------------------------------------

log_step "Gatekeeper assessment"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG" ||
  die "spctl rejected the DMG"

MOUNT="$(mktemp -d "${TMPDIR:-/tmp}/graph-dmg.XXXXXX")"
cleanup_mount() { hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || true; rmdir "$MOUNT" 2>/dev/null || true; }
trap cleanup_mount EXIT
hdiutil attach "$DMG" -nobrowse -readonly -noverify -mountpoint "$MOUNT" -quiet ||
  die "could not mount the DMG for assessment"
spctl --assess --type execute --verbose=2 "$MOUNT/$(basename "$APP")" ||
  die "spctl rejected the app inside the DMG"
cleanup_mount
trap - EXIT

log_step_end
log_ok "${DMG#"$GRAPH_REPO_ROOT"/} is signed, notarized and stapled"
printf 'dmg=%s\n' "$DMG"
