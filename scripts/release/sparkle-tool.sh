#!/usr/bin/env bash
# sparkle-tool.sh — run one of Sparkle's command line tools from the SPM artifact.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/sparkle-tool.sh <tool> [args...]
       scripts/release/sparkle-tool.sh --path [tool]

Runs Sparkle's bundled tools (the exact version pinned by the Xcode project)
from build/release/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/.
If they are missing, packages are resolved first with
  xcodebuild -resolvePackageDependencies -derivedDataPath build/release/DerivedData

Tools: sign_update, generate_keys, generate_appcast, BinaryDelta

Examples:
  # one-time: create the EdDSA key pair in the login Keychain, print the public key
  scripts/release/sparkle-tool.sh generate_keys
  # print the existing public key only
  scripts/release/sparkle-tool.sh generate_keys -p
  # back up the private key (store it in a password manager, never in git)
  scripts/release/sparkle-tool.sh generate_keys -x sparkle_private_key.txt

Options:
  --path [tool]   print the bin directory (or the tool's path) and exit
  -h, --help      show this help
EOF
}

BIN_DIR="$GRAPH_DERIVED_DATA/SourcePackages/artifacts/sparkle/Sparkle/bin"
TOOLS=(sign_update generate_keys generate_appcast BinaryDelta)

ensure_tools() {
  if [[ -x "$BIN_DIR/sign_update" ]]; then
    return 0
  fi
  log_info "Sparkle tools not found in build/release/DerivedData; resolving Swift packages…"
  require_cmd xcodebuild
  mkdir -p "$GRAPH_BUILD_DIR"
  if ! xcodebuild -resolvePackageDependencies \
    -project "$GRAPH_PROJECT" \
    -scheme "$GRAPH_SCHEME" \
    -derivedDataPath "$GRAPH_DERIVED_DATA" \
    -onlyUsePackageVersionsFromResolvedFile >"$GRAPH_BUILD_DIR/resolve-packages.log" 2>&1; then
    tail -40 "$GRAPH_BUILD_DIR/resolve-packages.log" >&2
    die "package resolution failed (log: build/release/resolve-packages.log)"
  fi
  [[ -x "$BIN_DIR/sign_update" ]] ||
    die "Sparkle tools still missing at ${BIN_DIR#"$GRAPH_REPO_ROOT"/} — is the Sparkle package added to the project?"
}

case "${1:-}" in
  "" | -h | --help)
    usage
    [[ -n "${1:-}" ]] && exit 0
    exit 1
    ;;
  --path)
    ensure_tools
    if [[ -n "${2:-}" ]]; then
      printf '%s\n' "$BIN_DIR/$2"
    else
      printf '%s\n' "$BIN_DIR"
    fi
    exit 0
    ;;
esac

TOOL="$1"
shift
valid=0
for t in "${TOOLS[@]}"; do
  [[ "$t" == "$TOOL" ]] && valid=1
done
((valid)) || die "unknown Sparkle tool '$TOOL' (one of: ${TOOLS[*]})"

ensure_tools

# Graph keeps its EdDSA key under its own Keychain account so it never shares
# (or silently reuses) the default "ed25519" key of another app on this Mac.
# Applies to generate_keys and to Keychain-based sign_update; an explicit
# --account, or signing from --ed-key-file, is left untouched.
SPARKLE_ACCOUNT="${GRAPH_SPARKLE_ACCOUNT:-$GRAPH_BUNDLE_ID}"
if [[ "$TOOL" == "generate_keys" || "$TOOL" == "sign_update" ]]; then
  add_account=1
  for arg in "$@"; do
    case "$arg" in
      --account | --account=* | --ed-key-file | --ed-key-file=* | -s) add_account=0 ;;
    esac
  done
  if ((add_account)); then
    set -- --account "$SPARKLE_ACCOUNT" "$@"
  fi
fi
exec "$BIN_DIR/$TOOL" "$@"
