#!/usr/bin/env bash
# build.sh — archive Graph unsigned, then codesign it inside-out with Developer ID.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/build.sh [--expect-version V] [--expect-build N] [--allow-placeholders]

1. xcodebuild archive (Release, CODE_SIGNING_ALLOWED=NO) with
   -derivedDataPath build/release/DerivedData -> build/release/Graph.xcarchive
2. ditto the app to build/release/Graph.app, xattr -cr
3. codesign inside-out with hardened runtime + secure timestamp:
   Sparkle Installer.xpc, Downloader.xpc (--preserve-metadata=entitlements),
   Autoupdate, Updater.app, Sparkle.framework, any other embedded code, the helper
   executables beside the app's own (Contents/MacOS/graph-askpass),
   Contents/SharedSupport/graph-cli, the app
4. codesign --verify --deep --strict, then every Mach-O file must be universal,
   hardened and signed by the same team; Info.plist checks

Signing identity: GRAPH_SIGN_IDENTITY (certificate name or SHA-1). When unset,
the first valid "Developer ID Application: … (XMHV5GH2Z7)" is used with a
warning — this keychain has two, so pin one in .env.release.
GRAPH_SIGN_IDENTITY=- signs ad-hoc, for dry runs on a machine without the
certificate; release.sh never publishes such a build.

Options:
  --expect-version V     fail unless CFBundleShortVersionString == V
  --expect-build N       fail unless CFBundleVersion == N
  --allow-placeholders   only warn (instead of failing) when SUPublicEDKey is empty or
                         SUFeedURL is not the release feed yet (dry runs)
  -h, --help             show this help
EOF
}

EXPECT_VERSION=""
EXPECT_BUILD=""
ALLOW_PLACEHOLDERS=0
while (($#)); do
  case "$1" in
    --expect-version) EXPECT_VERSION="${2:?}"; shift 2 ;;
    --expect-build) EXPECT_BUILD="${2:?}"; shift 2 ;;
    --allow-placeholders) ALLOW_PLACEHOLDERS=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

load_env_release
require_cmd xcodebuild xcrun codesign security ditto xattr plutil python3 file lipo

ARCHIVE="$GRAPH_BUILD_DIR/$GRAPH_APP_NAME.xcarchive"
LOG_DIR="$GRAPH_BUILD_DIR/logs"
mkdir -p "$LOG_DIR"

# --- toolchain vs deployment target ------------------------------------------

log_step "Checking toolchain"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
DEPLOYMENT_TARGET="$(pbxproj_values MACOSX_DEPLOYMENT_TARGET | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
[[ -n "$DEPLOYMENT_TARGET" ]] || die "MACOSX_DEPLOYMENT_TARGET not found in the project"
log_info "$(xcodebuild -version | tr '\n' ' ')— macOS SDK $SDK_VERSION, deployment target $DEPLOYMENT_TARGET"
version_ge "$SDK_VERSION" "$DEPLOYMENT_TARGET" ||
  die "the selected Xcode's macOS SDK ($SDK_VERSION) is older than the deployment target ($DEPLOYMENT_TARGET); select a newer Xcode (sudo xcode-select -s …)"

SIGN_SHA="$(resolve_sign_identity)"
SIGN_NAME="$(identity_name_for_sha "$SIGN_SHA")"
log_info "signing identity: $SIGN_NAME ($SIGN_SHA)"

# --- archive -------------------------------------------------------------------

log_step "Archiving $GRAPH_SCHEME (unsigned)"
rm -rf "$ARCHIVE" "$GRAPH_APP_PATH"
POLAR_BUILD_ARGS=()
for setting in \
  GRAPH_POLAR_ORG_ID \
  GRAPH_POLAR_BENEFIT_PERSONAL_ID \
  GRAPH_POLAR_BENEFIT_LIFETIME_ID \
  GRAPH_POLAR_BENEFIT_TEAM_ID \
  GRAPH_POLAR_CHECKOUT_URL \
  GRAPH_POLAR_PORTAL_URL; do
  if [[ -n "${!setting:-}" ]]; then
    POLAR_BUILD_ARGS+=("$setting=${!setting}")
  fi
done
if ! xcodebuild archive \
  -project "$GRAPH_PROJECT" \
  -scheme "$GRAPH_SCHEME" \
  -configuration Release \
  -destination "generic/platform=macOS" \
  -onlyUsePackageVersionsFromResolvedFile \
  -archivePath "$ARCHIVE" \
  -derivedDataPath "$GRAPH_DERIVED_DATA" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  ONLY_ACTIVE_ARCH=NO \
  ${POLAR_BUILD_ARGS[@]+"${POLAR_BUILD_ARGS[@]}"} \
  >"$LOG_DIR/archive.log" 2>&1; then
  grep -E "error:|\*\* ARCHIVE FAILED" "$LOG_DIR/archive.log" | head -40 >&2 || true
  tail -60 "$LOG_DIR/archive.log" >&2
  die "xcodebuild archive failed (full log: build/release/logs/archive.log)"
fi
ARCHIVED_APP="$ARCHIVE/Products/Applications/$GRAPH_APP_NAME.app"
[[ -d "$ARCHIVED_APP" ]] || die "archive has no $GRAPH_APP_NAME.app (build/release/logs/archive.log)"
log_ok "archived to ${ARCHIVE#"$GRAPH_REPO_ROOT"/}"

# --- export + sign -------------------------------------------------------------

log_step "Signing inside-out"
ditto "$ARCHIVED_APP" "$GRAPH_APP_PATH"
xattr -cr "$GRAPH_APP_PATH"

TIMESTAMP=--timestamp
[[ "$SIGN_SHA" == "-" ]] && TIMESTAMP=--timestamp=none

sign() { # sign PATH [extra codesign args...]
  local target="$1"
  shift
  codesign --force --sign "$SIGN_SHA" --options runtime "$TIMESTAMP" "$@" "$target" ||
    die "codesign failed for ${target#"$GRAPH_APP_PATH"/}"
  log_ok "signed ${target#"$GRAPH_APP_PATH"/}"
}

FRAMEWORKS="$GRAPH_APP_PATH/Contents/Frameworks"
SPARKLE="$FRAMEWORKS/Sparkle.framework"
if [[ -d "$SPARKLE" ]]; then
  SPARKLE_V="$SPARKLE/Versions/B"
  [[ -d "$SPARKLE_V" ]] || SPARKLE_V="$SPARKLE/Versions/$(readlink "$SPARKLE/Versions/Current")"
  [[ -d "$SPARKLE_V/XPCServices/Installer.xpc" ]] && sign "$SPARKLE_V/XPCServices/Installer.xpc"
  [[ -d "$SPARKLE_V/XPCServices/Downloader.xpc" ]] &&
    sign "$SPARKLE_V/XPCServices/Downloader.xpc" --preserve-metadata=entitlements
  [[ -f "$SPARKLE_V/Autoupdate" ]] && sign "$SPARKLE_V/Autoupdate"
  [[ -d "$SPARKLE_V/Updater.app" ]] && sign "$SPARKLE_V/Updater.app"
  sign "$SPARKLE"
else
  log_warn "Sparkle.framework is not embedded in the app — updates will not work"
fi

# Any other embedded code (none today; keeps future additions signed).
if [[ -d "$FRAMEWORKS" ]]; then
  while IFS= read -r -d '' extra; do
    sign "$extra"
  done < <(find "$FRAMEWORKS" -mindepth 1 -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) \
    ! -name 'Sparkle.framework' -print0)
fi
for dir in "$GRAPH_APP_PATH/Contents/Helpers" "$GRAPH_APP_PATH/Contents/Library/LoginItems" "$GRAPH_APP_PATH/Contents/PlugIns"; do
  [[ -d "$dir" ]] || continue
  while IFS= read -r -d '' extra; do
    sign "$extra"
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -print0)
done

# Command line tools that sit beside the app's executable (graph-askpass, which git and ssh run).
# Notarization rejects the app if one of them keeps the linker's ad-hoc signature.
MAIN_EXECUTABLE="$(plist_value "$GRAPH_APP_PATH/Contents/Info.plist" CFBundleExecutable)"
[[ -x "$GRAPH_APP_PATH/Contents/MacOS/graph-askpass" ]] ||
  die "Contents/MacOS/graph-askpass is missing: git and ssh could not ask for passwords"
while IFS= read -r -d '' extra; do
  [[ "$(basename "$extra")" == "$MAIN_EXECUTABLE" ]] && continue
  identifier="$(basename "$extra")"
  [[ "$identifier" == graph-askpass ]] && identifier="$GRAPH_BUNDLE_ID.askpass"
  sign "$extra" --identifier "$identifier"
done < <(find "$GRAPH_APP_PATH/Contents/MacOS" -mindepth 1 -maxdepth 1 -type f -print0)

# The `graph` CLI, which the app copies into Contents/SharedSupport.
GRAPH_CLI="$GRAPH_APP_PATH/Contents/SharedSupport/graph-cli"
[[ -x "$GRAPH_CLI" ]] || die "Contents/SharedSupport/graph-cli is missing: the graph command could not be installed"
sign "$GRAPH_CLI" --identifier "$GRAPH_BUNDLE_ID.cli"

# No entitlements file: App Sandbox is off and hardened runtime needs no exceptions.
sign "$GRAPH_APP_PATH"

# --- verify --------------------------------------------------------------------

log_step "Verifying"
if ! verify_out="$(codesign --verify --deep --strict --verbose=2 "$GRAPH_APP_PATH" 2>&1)"; then
  printf '%s\n' "$verify_out" >&2
  die "codesign --verify --deep --strict failed"
fi
printf '%s\n' "$verify_out" | sed 's/^/  /' >&2

# Every Mach-O file in the bundle, not only the app: this is what notarization looks at.
macho_count=0
while IFS= read -r -d '' file; do
  file -b "$file" | grep -q 'Mach-O' || continue
  macho_count=$((macho_count + 1))
  name="${file#"$GRAPH_APP_PATH"/}"
  archs="$(lipo -archs "$file")"
  [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || die "$name is not universal (has: $archs)"
  details="$(codesign -dvv "$file" 2>&1)" || die "$name is not signed"
  grep -Eq "flags=.*runtime" <<<"$details" || die "$name: hardened runtime flag missing"
  if [[ "$SIGN_SHA" != "-" ]]; then
    grep -q "^TeamIdentifier=$GRAPH_TEAM_ID$" <<<"$details" || die "$name is not signed by team $GRAPH_TEAM_ID"
    grep -q "^Authority=Developer ID Application:" <<<"$details" || die "$name is not signed with a Developer ID Application certificate"
    grep -q "^Timestamp=" <<<"$details" || die "$name: secure timestamp missing"
  fi
done < <(find "$GRAPH_APP_PATH" -type f -print0)
((macho_count > 1)) || die "found only $macho_count Mach-O file(s) in the app"
log_ok "$macho_count Mach-O files: universal, hardened runtime, signed by $SIGN_NAME"

INFO="$GRAPH_APP_PATH/Contents/Info.plist"
BUNDLE_ID="$(plist_value "$INFO" CFBundleIdentifier)"
SHORT_VERSION="$(plist_value "$INFO" CFBundleShortVersionString)"
BUNDLE_VERSION="$(plist_value "$INFO" CFBundleVersion)"
MIN_OS="$(plist_value "$INFO" LSMinimumSystemVersion)"
FEED_URL="$(plist_value "$INFO" SUFeedURL)"
PUBLIC_KEY="$(plist_value "$INFO" SUPublicEDKey)"

[[ "$BUNDLE_ID" == "$GRAPH_BUNDLE_ID" ]] || die "unexpected bundle id $BUNDLE_ID"
[[ -z "$EXPECT_VERSION" || "$SHORT_VERSION" == "$EXPECT_VERSION" ]] ||
  die "CFBundleShortVersionString is $SHORT_VERSION, expected $EXPECT_VERSION"
[[ -z "$EXPECT_BUILD" || "$BUNDLE_VERSION" == "$EXPECT_BUILD" ]] ||
  die "CFBundleVersion is $BUNDLE_VERSION, expected $EXPECT_BUILD"

placeholder_problem() {
  if ((ALLOW_PLACEHOLDERS)); then log_warn "$1"; else die "$1"; fi
}
# shellcheck disable=SC2016  # literal "$(": an unexpanded build setting
if [[ -z "$PUBLIC_KEY" || "$PUBLIC_KEY" == '$('* ]]; then
  placeholder_problem "SUPublicEDKey is empty — set the SPARKLE_PUBLIC_ED_KEY build setting (./release setup; see docs/RELEASE_GUIDE.md)"
fi
if [[ "$FEED_URL" != "$GRAPH_FEED_URL" ]]; then
  placeholder_problem "SUFeedURL is '$FEED_URL', expected $GRAPH_FEED_URL (./release setup)"
fi

POLAR_ORG="$(plist_value "$INFO" GraphPolarOrganizationID)"
POLAR_BEN_PERSONAL="$(plist_value "$INFO" GraphPolarBenefitPersonalID)"
POLAR_BEN_LIFETIME="$(plist_value "$INFO" GraphPolarBenefitLifetimeID)"
POLAR_BEN_TEAM="$(plist_value "$INFO" GraphPolarBenefitTeamID)"
# shellcheck disable=SC2016
if [[ -z "$POLAR_ORG" || "$POLAR_ORG" == '$('* ]]; then
  log_warn "GraphPolarOrganizationID is empty — Polar licensing will stay inactive in this build (set GRAPH_POLAR_* in .env.release or CI vars)"
elif [[ -z "$POLAR_BEN_PERSONAL$POLAR_BEN_LIFETIME$POLAR_BEN_TEAM" ]]; then
  placeholder_problem "GraphPolarOrganizationID is set, but no GraphPolarBenefit*ID is configured"
fi

log_step_end
log_ok "built ${GRAPH_APP_PATH#"$GRAPH_REPO_ROOT"/}: $SHORT_VERSION ($BUNDLE_VERSION), min macOS $MIN_OS, feed $FEED_URL"
printf 'app=%s\n' "$GRAPH_APP_PATH"
printf 'version=%s\n' "$SHORT_VERSION"
printf 'build_number=%s\n' "$BUNDLE_VERSION"
