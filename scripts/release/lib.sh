# shellcheck shell=bash disable=SC2034  # constants are used by the scripts that source this file
# lib.sh — shared helpers for scripts/release/*. Source it, do not execute it.
#
#   SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#   # shellcheck source=lib.sh
#   source "$SCRIPT_DIR/lib.sh"
#
# Provides: logging (GitHub annotations when CI=true), die, require_cmd,
# require_env, repo paths/constants, .env.release loading, identity
# resolution, version comparison.

if [[ -n "${_GRAPH_RELEASE_LIB_LOADED:-}" ]]; then
  return 0
fi
_GRAPH_RELEASE_LIB_LOADED=1

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

GRAPH_RELEASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GRAPH_REPO_ROOT="$(cd "$GRAPH_RELEASE_DIR/../.." && pwd)"

GRAPH_PROJECT="$GRAPH_REPO_ROOT/Graph.xcodeproj"
GRAPH_PBXPROJ="$GRAPH_PROJECT/project.pbxproj"
# XcodeGen's spec is where version numbers and update settings are edited; the pbxproj is generated
# from it and committed, so every write goes to both files.
GRAPH_PROJECT_YML="$GRAPH_REPO_ROOT/project.yml"
GRAPH_SCHEME="Graph"
GRAPH_APP_NAME="Graph"            # product: Graph.app
GRAPH_DMG_PREFIX="Graph"          # artifact: Graph-<version>.dmg
GRAPH_DMG_VOLNAME="Graph"
GRAPH_BUNDLE_ID="com.trongduong.graph"
GRAPH_TEAM_ID="XMHV5GH2Z7"
GRAPH_APPCAST="$GRAPH_REPO_ROOT/appcast.xml"
# Kept apart from build/, where Xcode and Runner put development builds.
GRAPH_BUILD_DIR="$GRAPH_REPO_ROOT/build/release"
GRAPH_DERIVED_DATA="$GRAPH_BUILD_DIR/DerivedData"
GRAPH_APP_PATH="$GRAPH_BUILD_DIR/$GRAPH_APP_NAME.app"
GRAPH_APPCAST_PY="$GRAPH_RELEASE_DIR/appcast.py"
# Source, DMGs and the update feed live in one public repository. The feed is published from a
# separate branch so the release commit/tag can be pushed before its DMG is uploaded.
GRAPH_RELEASES_REPO="duongductrong/Graph"
GRAPH_RELEASES_BRANCH="updates"
GRAPH_FEED_URL="https://raw.githubusercontent.com/$GRAPH_RELEASES_REPO/$GRAPH_RELEASES_BRANCH/appcast.xml"
GRAPH_DOWNLOAD_BASE_URL="https://github.com/$GRAPH_RELEASES_REPO/releases/download"
# A notarytool keychain profile belongs to an Apple ID + team, not to one app, so the profile already
# made for Lens works here too.
GRAPH_DEFAULT_NOTARY_PROFILE="lensformac-notary"

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

is_ci() { [[ "${CI:-}" == "true" ]]; }

if [[ -t 2 ]] && ! is_ci; then
  _C_RED=$'\033[31m' _C_YEL=$'\033[33m' _C_BLU=$'\033[34m' _C_GRN=$'\033[32m' _C_BLD=$'\033[1m' _C_RST=$'\033[0m'
else
  _C_RED='' _C_YEL='' _C_BLU='' _C_GRN='' _C_BLD='' _C_RST=''
fi

log_info() { printf '%s==>%s %s\n' "$_C_BLU" "$_C_RST" "$*" >&2; }
log_ok() { printf '%s ok%s %s\n' "$_C_GRN" "$_C_RST" "$*" >&2; }

log_warn() {
  if is_ci; then
    printf '::warning::%s\n' "$*" >&2
  else
    printf '%swarning:%s %s\n' "$_C_YEL" "$_C_RST" "$*" >&2
  fi
}

log_error() {
  if is_ci; then
    printf '::error::%s\n' "$*" >&2
  else
    printf '%serror:%s %s\n' "$_C_RED" "$_C_RST" "$*" >&2
  fi
}

# log_step "Title" — a visible section header (a collapsible group on CI).
_GRAPH_GROUP_OPEN=0
log_step() {
  if is_ci; then
    if [[ "$_GRAPH_GROUP_OPEN" == 1 ]]; then printf '::endgroup::\n' >&2; fi
    printf '::group::%s\n' "$*" >&2
    _GRAPH_GROUP_OPEN=1
  else
    printf '\n%s%s── %s%s\n' "$_C_BLD" "$_C_BLU" "$*" "$_C_RST" >&2
  fi
}
log_step_end() {
  if is_ci && [[ "$_GRAPH_GROUP_OPEN" == 1 ]]; then
    printf '::endgroup::\n' >&2
    _GRAPH_GROUP_OPEN=0
  fi
}

die() {
  log_error "$*"
  exit 1
}

# ---------------------------------------------------------------------------
# Requirements
# ---------------------------------------------------------------------------

require_cmd() {
  local missing=()
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if ((${#missing[@]})); then
    die "missing required tool(s): ${missing[*]}"
  fi
}

require_env() {
  local missing=()
  local name
  for name in "$@"; do
    [[ -n "${!name:-}" ]] || missing+=("$name")
  done
  if ((${#missing[@]})); then
    die "missing required environment variable(s): ${missing[*]} (see .env.release.example)"
  fi
}

# Populate an argument array without printing credentials. Prefer an explicitly configured
# Apple ID, then an ASC key; local releases can keep using their Keychain profile.
configure_notary_auth() {
  notary_auth=()
  if [[ -n "${APPLE_ID:-}${APPLE_TEAM_ID:-}${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    require_env APPLE_ID APPLE_TEAM_ID APPLE_APP_SPECIFIC_PASSWORD
    notary_auth=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_SPECIFIC_PASSWORD")
  elif [[ -n "${ASC_API_KEY_PATH:-}${ASC_API_KEY_ID:-}${ASC_API_ISSUER_ID:-}" ]]; then
    require_env ASC_API_KEY_PATH ASC_API_KEY_ID ASC_API_ISSUER_ID
    [[ -s "$ASC_API_KEY_PATH" ]] || die "ASC_API_KEY_PATH is missing or empty"
    notary_auth=(--key "$ASC_API_KEY_PATH" --key-id "$ASC_API_KEY_ID" --issuer "$ASC_API_ISSUER_ID")
  elif is_ci; then
    die "CI notarization needs APPLE_ID, APPLE_TEAM_ID and APPLE_APP_SPECIFIC_PASSWORD, or the ASC_API_KEY_* credentials"
  else
    notary_auth=(--keychain-profile "${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE}")
  fi
}

# ---------------------------------------------------------------------------
# .env.release (local only; CI gets everything from secrets/vars)
# ---------------------------------------------------------------------------

# Loads KEY=VALUE lines from .env.release. Variables already present in the
# environment win, so `GRAPH_SIGN_IDENTITY=... scripts/release/build.sh` works.
# The file is parsed, never sourced: no command substitution, no globbing.
load_env_release() {
  local file="${GRAPH_ENV_FILE:-$GRAPH_REPO_ROOT/.env.release}"
  if is_ci || [[ ! -f "$file" ]]; then
    return 0
  fi
  local line key value name
  name="$(basename "$file")"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    line="${line#export }"
    if [[ ! "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      log_warn "ignoring malformed line in $name: $line"
      continue
    fi
    key="${BASH_REMATCH[1]}"
    value="${BASH_REMATCH[2]}"
    # Strip one level of matching quotes.
    if [[ "$value" =~ ^\"(.*)\"$ ]] || [[ "$value" =~ ^\'(.*)\'$ ]]; then
      value="${BASH_REMATCH[1]}"
    fi
    if [[ -z "${!key:-}" ]]; then
      export "$key=$value"
    fi
  done <"$file"
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# version_ge A B — true when dotted version A >= B (1.0 == 1.0.0).
version_ge() {
  python3 -I -c '
import sys
def parse(v):
    return [int(x) for x in v.split(".")]
a, b = parse(sys.argv[1]), parse(sys.argv[2])
n = max(len(a), len(b))
a += [0] * (n - len(a)); b += [0] * (n - len(b))
sys.exit(0 if a >= b else 1)
' "$1" "$2"
}

# pbxproj_values KEY [PBXPROJ] — print the unique values of a build setting.
pbxproj_values() {
  local key="$1" file="${2:-$GRAPH_PBXPROJ}"
  sed -nE "s/^[[:space:]]*${key} = \"?([^\";]*)\"?;.*/\\1/p" "$file" | sort -u
}

# yml_value KEY [PROJECT_YML] — the unique values of a build setting in project.yml.
yml_value() {
  local key="$1" file="${2:-$GRAPH_PROJECT_YML}"
  sed -nE -e "s/^[[:space:]]*${key}:[[:space:]]*\"([^\"]*)\"[[:space:]]*(#.*)?$/\\1/p" \
    -e "s/^[[:space:]]*${key}:[[:space:]]*([^\"#[:space:]][^#[:space:]]*)[[:space:]]*(#.*)?$/\\1/p" "$file" | sort -u
}

# set_project_setting KEY VALUE [PROJECT_YML] [PBXPROJ] — write one build setting to both files, quoted
# the way XcodeGen writes it, so `xcodegen generate` afterwards changes nothing.
set_project_setting() {
  local key="$1" value="$2" yml="${3:-$GRAPH_PROJECT_YML}" pbx="${4:-$GRAPH_PBXPROJ}" pbx_value
  [[ "$value" != *[\"\\]* && "$value" != *$'\n'* ]] || die "refusing to write $key: value contains a quote, backslash or newline"
  if [[ "$value" =~ ^[A-Za-z0-9_./]+$ && "$value" != *//* ]]; then pbx_value="$value"; else pbx_value="\"$value\""; fi
  grep -qE "^[[:space:]]*${key}:" "$yml" || die "$key is not set anywhere in $yml"
  grep -qE "^[[:space:]]*${key} = " "$pbx" || die "$key is missing from $pbx (run xcodegen generate)"
  rewrite_lines "$yml" "^(\\s*${key}:\\s*).*\$" "\"$value\""
  rewrite_lines "$pbx" "^(\\s*${key} = ).*;\$" "$pbx_value;"
  [[ "$(yml_value "$key" "$yml")" == "$value" ]] || die "failed to write $key to $yml"
  [[ "$(pbxproj_values "$key" "$pbx")" == "$value" ]] || die "failed to write $key to $pbx"
}

# rewrite_lines FILE REGEX REPLACEMENT — every matching line becomes <group 1><REPLACEMENT>.
rewrite_lines() {
  local tmp
  tmp="$(mktemp "$1.XXXXXX")"
  RE="$2" NEW="$3" perl -pe 's/$ENV{RE}/$1$ENV{NEW}/' "$1" >"$tmp" || { rm -f "$tmp"; die "could not rewrite $1"; }
  # cat > keeps the original file's inode and permissions.
  cat "$tmp" >"$1"
  rm -f "$tmp"
}

# project_settings_drift — prints each setting whose value differs between project.yml and the pbxproj.
project_settings_drift() {
  local key yml pbx
  for key in MARKETING_VERSION CURRENT_PROJECT_VERSION GRAPH_UPDATE_FEED_URL SPARKLE_PUBLIC_ED_KEY; do
    yml="$(yml_value "$key")"
    pbx="$(pbxproj_values "$key")"
    [[ "$yml" == "$pbx" ]] || printf '%s: project.yml has "%s", the pbxproj has "%s"\n' "$key" "$yml" "$pbx"
  done
}

# xcodeproj_in_sync — true when `xcodegen generate` would leave the committed pbxproj unchanged.
# Generates into a temporary copy; the working tree is not touched.
xcodeproj_in_sync() {
  local tmp copy rc=0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/graph-xcodegen.XXXXXX")"
  copy="$tmp/$(basename "$GRAPH_REPO_ROOT")"
  mkdir -p "$copy"
  (cd "$GRAPH_REPO_ROOT" && git ls-files -z --cached --others --exclude-standard -- \
    project.yml Graph AskpassHelper GraphCLI GraphTests Vendor Config Graph.xcodeproj |
    while IFS= read -r -d '' f; do [[ -e "$f" ]] && printf '%s\0' "$f"; done |
    tar --null -T - -cf "$tmp/source.tar") || rc=1
  # Use a seekable archive so the project check can copy the large native grammar sources
  # without a producer/reader pipe closing before the archive has been fully written.
  if ((rc == 0)); then
    tar -xf "$tmp/source.tar" -C "$copy" || rc=1
  fi
  if ((rc == 0)); then
    (cd "$copy" && xcodegen generate --quiet) >/dev/null 2>&1 &&
      # Compare as sorted lines: XcodeGen orders the two copy phases (graph-askpass, graph-cli)
      # differently from run to run.
      cmp -s <(LC_ALL=C sort "$copy/Graph.xcodeproj/project.pbxproj") <(LC_ALL=C sort "$GRAPH_PBXPROJ") || rc=1
  fi
  rm -rf "$tmp"
  return "$rc"
}

file_size() { stat -f%z "$1"; }

plist_value() { # plist_value PLIST KEY
  plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
}

# dmg_url VERSION — public download URL of a release's DMG.
dmg_url() { printf '%s/v%s/%s-%s.dmg' "$GRAPH_DOWNLOAD_BASE_URL" "$1" "$GRAPH_DMG_PREFIX" "$1"; }

# live_feed FILE — fetch the published appcast through the API (raw.githubusercontent.com caches for
# minutes). 0: written; 1: the repository has no feed yet; 2: could not read it.
live_feed() {
  local err
  if err="$(gh api -H 'Accept: application/vnd.github.raw' \
    "repos/$GRAPH_RELEASES_REPO/contents/appcast.xml?ref=$GRAPH_RELEASES_BRANCH" 2>&1 >/dev/null)"; then
    gh api -H 'Accept: application/vnd.github.raw' \
      "repos/$GRAPH_RELEASES_REPO/contents/appcast.xml?ref=$GRAPH_RELEASES_BRANCH" >"$1" 2>/dev/null || return 2
    return 0
  fi
  grep -q 'HTTP 404' <<<"$err" && return 1
  return 2
}

# resolve_sign_identity — prints the SHA-1 of the Developer ID Application
# identity to sign with.
#   GRAPH_SIGN_IDENTITY set: accepts a SHA-1 or a (sub)name; must resolve to
#     exactly one certificate of team $GRAPH_TEAM_ID.
#   unset: picks the first valid "Developer ID Application: … (TEAM)" and
#     warns, because this keychain has more than one.
resolve_sign_identity() {
  if [[ "${GRAPH_SIGN_IDENTITY:-}" == "-" ]]; then
    printf -- '-\n' # ad-hoc: release.sh accepts it only in --dry-run
    return 0
  fi
  local listing
  listing="$(security find-identity -v -p codesigning 2>/dev/null |
    grep -E '^[[:space:]]*[0-9]+\) [0-9A-F]{40} "Developer ID Application: .*\('"$GRAPH_TEAM_ID"'\)"' |
    grep -v 'CSSMERR' || true)"
  if [[ -z "$listing" ]]; then
    die "no valid 'Developer ID Application: … ($GRAPH_TEAM_ID)' identity in the keychain search list"
  fi

  # "<sha>\t<name>" unique by SHA-1
  local pairs
  pairs="$(printf '%s\n' "$listing" |
    sed -E 's/^[[:space:]]*[0-9]+\) ([0-9A-F]{40}) "(.*)"$/\1	\2/' | sort -u -k1,1)"

  local wanted="${GRAPH_SIGN_IDENTITY:-}" matches
  if [[ -n "$wanted" ]]; then
    if [[ "$wanted" =~ ^[0-9A-Fa-f]{40}$ ]]; then
      local upper
      upper="$(printf '%s' "$wanted" | tr '[:lower:]' '[:upper:]')"
      matches="$(printf '%s\n' "$pairs" | awk -F'\t' -v s="$upper" '$1 == s')"
    else
      # exact certificate name first, then a unique substring
      matches="$(printf '%s\n' "$pairs" | awk -F'\t' -v n="$wanted" '$2 == n')"
      if [[ -z "$matches" ]]; then
        matches="$(printf '%s\n' "$pairs" | awk -F'\t' -v n="$wanted" 'index($2, n) > 0')"
      fi
    fi
    local count
    count="$(printf '%s' "$matches" | grep -c . || true)"
    if [[ "$count" == 0 ]]; then
      die "GRAPH_SIGN_IDENTITY='$wanted' does not match any valid Developer ID Application identity of team $GRAPH_TEAM_ID. Available:"$'\n'"$pairs"
    elif [[ "$count" != 1 ]]; then
      die "GRAPH_SIGN_IDENTITY='$wanted' is ambiguous (matches $count certificates). Pin the SHA-1 instead:"$'\n'"$matches"
    fi
  else
    matches="$(printf '%s\n' "$pairs" | head -1)"
    local total
    total="$(printf '%s\n' "$pairs" | grep -c .)"
    if [[ "$total" -gt 1 ]]; then
      log_warn "GRAPH_SIGN_IDENTITY is not set and $total Developer ID identities exist; auto-picked '$(cut -f2 <<<"$matches")' ($(cut -f1 <<<"$matches")). Pin it in .env.release (or the GRAPH_SIGN_IDENTITY CI variable) so every release is signed by the same certificate."
    fi
  fi
  printf '%s\n' "$matches" | cut -f1
}

identity_name_for_sha() {
  if [[ "$1" == "-" ]]; then
    echo "ad-hoc (no certificate)"
    return 0
  fi
  security find-identity -v -p codesigning 2>/dev/null |
    sed -nE 's/^[[:space:]]*[0-9]+\) '"$1"' "(.*)"$/\1/p' | head -1
}
