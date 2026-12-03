#!/usr/bin/env bash
# github-release.sh — create (or complete) the GitHub Release for a tag that
# release.sh has already pushed: title = tag, prerelease for betas, body =
# release notes + contributors + distribution notes, DMG attached.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/github-release.sh --version X.Y.Z[-beta.N] [--dmg FILE] [--notes FILE] [--appcast FILE] [--dry-run]

Creates the GitHub Release v<version>:
  - name = tag, marked "Pre-release" for -beta.N versions, "Latest" for stable
  - body = release notes (--notes, else the CHANGELOG.md entry, else git log)
           + ### Contributors + ### Distribution Notes (SHA-256, download, feed)
  - asset = Graph-<version>.dmg (the exact file published on R2)

Safe to re-run (recovery): an existing release gets its notes refreshed and the
DMG uploaded only when missing. The tag must already be on origin.

Options:
  --version V   release version (required)
  --dmg FILE    DMG to attach (default build/release/Graph-<version>.dmg, else it is
                downloaded from $GRAPH_UPDATES_BASE_URL/releases/ and checked against
                the appcast length)
  --notes FILE  markdown body (default: CHANGELOG.md entry, else appcast.py notes-md)
  --appcast F   appcast to read length/min macOS from (default: repo appcast.xml)
  --dry-run     print the release that would be created; change nothing

Needs: gh (authenticated locally, or GH_TOKEN on CI) with contents:write.
EOF
}

load_env_release

VERSION="" DMG="" NOTES="" DRY_RUN=0 APPCAST="$GRAPH_APPCAST"
while (($#)); do
  case "$1" in
    --version) VERSION="${2:-}"; shift ;;
    --dmg) DMG="${2:-}"; shift ;;
    --notes) NOTES="${2:-}"; shift ;;
    --appcast) APPCAST="${2:-}"; shift ;;
    --dry-run) DRY_RUN=1 ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
  shift
done
[[ -n "$VERSION" ]] || { usage >&2; die "--version is required"; }
VERSION="${VERSION#v}"
TAG="v$VERSION"
PRERELEASE=0
[[ "$VERSION" == *-beta.* ]] && PRERELEASE=1

cd "$GRAPH_REPO_ROOT"
require_cmd git gh python3 shasum curl
BASE_URL="$(updates_base_url)"
ASSET_NAME="${GRAPH_DMG_PREFIX}-${VERSION}.dmg"
DMG_URL="${BASE_URL}/releases/${ASSET_NAME}"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/graph-ghrelease.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

if ! ((DRY_RUN)); then
  if [[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]] && ! gh auth status >/dev/null 2>&1; then
    die "gh is not authenticated (run 'gh auth login', or set GH_TOKEN on CI)"
  fi
  [[ -n "${GH_TOKEN:-}" ]] || [[ -z "${GITHUB_TOKEN:-}" ]] || export GH_TOKEN="$GITHUB_TOKEN"
  git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1 ||
    die "tag $TAG is not on origin; push it first (release.sh does this before calling me)"
fi

# --- appcast facts ------------------------------------------------------------------------

APPCAST_FACTS="$(python3 -I - "$APPCAST" "$VERSION" <<'PY' || true
import sys, xml.etree.ElementTree as ET
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
for item in ET.parse(sys.argv[1]).getroot().iter("item"):
    if (item.findtext(ns + "shortVersionString") or "").strip() == sys.argv[2]:
        enc = item.find("enclosure")
        print(enc.get("length", "") if enc is not None else "", (item.findtext(ns + "minimumSystemVersion") or "").strip() or "-")
        break
PY
)"
read -r APPCAST_LENGTH MIN_SYSTEM <<<"${APPCAST_FACTS:-}" || true
if [[ -z "${APPCAST_LENGTH:-}" ]]; then
  ((DRY_RUN)) || die "appcast.xml has no item for $VERSION"
  log_warn "appcast.xml has no item for $VERSION yet (dry run)"
fi

# --- DMG ---------------------------------------------------------------------------------

[[ -n "$DMG" ]] || DMG="$GRAPH_BUILD_DIR/$ASSET_NAME"
if [[ ! -f "$DMG" ]]; then
  ((DRY_RUN)) && die "no DMG at $DMG"
  log_info "downloading $DMG_URL"
  DMG="$TMP_DIR/$ASSET_NAME"
  curl -sfL --max-time 600 -o "$DMG" "$DMG_URL" || die "could not download $DMG_URL"
fi
DMG_SIZE="$(file_size "$DMG")"
if [[ -n "${APPCAST_LENGTH:-}" && "$DMG_SIZE" != "$APPCAST_LENGTH" ]]; then
  die "$DMG is $DMG_SIZE bytes but the appcast says $APPCAST_LENGTH: refusing to attach a different file"
fi
SHA256="$(shasum -a 256 "$DMG" | awk '{print $1}')"
if [[ "$(basename "$DMG")" != "$ASSET_NAME" ]]; then
  cp "$DMG" "$TMP_DIR/$ASSET_NAME"
  DMG="$TMP_DIR/$ASSET_NAME"
fi

# --- body --------------------------------------------------------------------------------

BODY="$TMP_DIR/body.md"
if [[ -n "$NOTES" ]]; then
  [[ -f "$NOTES" ]] || die "--notes $NOTES does not exist"
  cat "$NOTES" >"$BODY"
elif python3 -I "$GRAPH_APPCAST_PY" changelog --version "$VERSION" --extract >"$BODY" 2>/dev/null; then
  :
else
  ref="HEAD"
  git rev-parse --verify --quiet "refs/tags/$TAG" >/dev/null && ref="$TAG"
  python3 -I "$GRAPH_APPCAST_PY" notes-md --version "$VERSION" --ref "$ref" --out "$BODY" 2>/dev/null
fi

# Contributors: GitHub logins of the commits in this release (names as a fallback).
REF="HEAD"
git rev-parse --verify --quiet "refs/tags/$TAG" >/dev/null && REF="$TAG"
describe=(describe --tags --abbrev=0 --match 'v[0-9]*' --exclude "$TAG")
((PRERELEASE)) || describe+=(--exclude 'v*-*')
PREV_TAG="$(git "${describe[@]}" "$REF" 2>/dev/null || true)"
CONTRIBUTORS=""
if ! ((DRY_RUN)) && [[ "$REF" == "$TAG" ]]; then
  NWO="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)"
  if [[ -n "$NWO" && -n "$PREV_TAG" ]]; then
    CONTRIBUTORS="$(gh api "repos/$NWO/compare/$PREV_TAG...$TAG" --jq '.commits[]? | select(.author != null) | "- @" + .author.login' 2>/dev/null | sort -u || true)"
  elif [[ -n "$NWO" ]]; then
    CONTRIBUTORS="$(gh api "repos/$NWO/commits?sha=$TAG&per_page=100" --jq '.[]? | select(.author != null) | "- @" + .author.login' 2>/dev/null | sort -u || true)"
  fi
fi
if [[ -z "$CONTRIBUTORS" ]]; then
  range="$REF"
  [[ -n "$PREV_TAG" ]] && range="$PREV_TAG..$REF"
  CONTRIBUTORS="$(git log "$range" --format='%an' 2>/dev/null | sort -u | sed 's/^/- /' || true)"
fi

{
  printf '\n\n### Contributors\n%s\n' "$CONTRIBUTORS"
  printf '\n### Distribution Notes\n\n'
  printf -- '- Developer ID signed and notarized by Apple; opens without Gatekeeper warnings.\n'
  [[ -n "${MIN_SYSTEM:-}" && "$MIN_SYSTEM" != "-" ]] && printf -- '- Requires macOS %s or later.\n' "$MIN_SYSTEM"
  printf -- '- Installed copies update in-app via Sparkle (%s channel).\n' "$( ((PRERELEASE)) && echo beta || echo stable)"
  printf -- '- Download: %s\n' "$DMG_URL"
  printf -- '- SHA-256 (`%s`): `%s`\n' "$ASSET_NAME" "$SHA256"
} >>"$BODY"

KIND="Latest"
((PRERELEASE)) && KIND="Pre-release"

if ((DRY_RUN)); then
  log_info "GitHub Release preview (not created): $TAG ($KIND), asset $ASSET_NAME ($DMG_SIZE bytes)"
  sed 's/^/    | /' "$BODY" >&2
  exit 0
fi

# --- create or complete ------------------------------------------------------------------

log_step "GitHub Release $TAG"
if gh release view "$TAG" >/dev/null 2>&1; then
  log_info "release $TAG already exists: refreshing notes"
  edit=(release edit "$TAG" --title "$TAG" --notes-file "$BODY")
  if ((PRERELEASE)); then edit+=(--prerelease); else edit+=(--prerelease=false --latest); fi
  gh "${edit[@]}" >/dev/null
  if gh release view "$TAG" --json assets --jq '.assets[].name' | grep -qx "$ASSET_NAME"; then
    log_info "$ASSET_NAME already attached"
  else
    gh release upload "$TAG" "$DMG" >/dev/null
  fi
else
  create=(release create "$TAG" "$DMG" --verify-tag --title "$TAG" --notes-file "$BODY")
  if ((PRERELEASE)); then create+=(--prerelease); else create+=(--latest); fi
  gh "${create[@]}" >/dev/null
fi

# verify
remote_size="$(gh release view "$TAG" --json assets --jq ".assets[] | select(.name == \"$ASSET_NAME\") | .size")"
[[ "$remote_size" == "$DMG_SIZE" ]] || die "GitHub asset $ASSET_NAME is '${remote_size:-missing}' bytes, expected $DMG_SIZE"
url="$(gh release view "$TAG" --json url --jq .url)"
log_ok "GitHub Release $TAG ($KIND): $url"
printf '%s\n' "$url"
