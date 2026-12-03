#!/usr/bin/env bash
# release.sh — build, notarize and publish a Graph release (local and CI run this same script).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/release.sh --channel stable|beta (--bump patch|minor|major | --version X.Y.Z[-beta.N])
                                  [--dry-run] [--no-notarize] [--no-upload] [--no-push]
                                  [--no-github-release]

Steps:
   1. preflight     clean tree; stable only from master, beta from master or beta;
                    git fetch --tags; refuse if behind upstream; tools, env and
                    Sparkle key match the project's SPARKLE_PUBLIC_ED_KEY
   2. appcast sync  merge items from origin/master + origin/beta appcast.xml;
                    refuse if the live R2 feed has items git does not know
   3. version       version.sh --write (MARKETING_VERSION + build number in project.yml
                   and the pbxproj)
   4. build         build.sh (unsigned archive -> inside-out Developer ID signing)
   5. dmg           dmg.sh (create-dmg -> sign -> notarize -> staple -> spctl)
   6. sparkle-sign  sparkle-sign.sh (EdDSA, verified against the app's SUPublicEDKey)
   7. notes         release-notes/<version>.md, else git log since the previous tag:
                    HTML for the appcast, markdown for CHANGELOG.md + the GitHub Release
   8. appcast       appcast.py add + validate
   9. upload        r2.sh upload-dmg (+ public URL check)
  10. commit + tag  chore(release): vX.Y.Z[-beta.N]  (project.yml + pbxproj + appcast.xml +
                   CHANGELOG.md),
                    annotated tag
  11. push          git push --atomic origin <branch> <tag>
  12. publish feed  sync-appcast.sh — the feed never points at a missing DMG
  13. gh release    github-release.sh: GitHub Release vX.Y.Z (pre-release for betas) with
                    the notes, contributors, SHA-256 and the DMG attached

Options:
  --channel NAME   stable | beta (required)
  --bump TYPE      patch | minor | major (required unless --version is given)
  --version X      release exactly this version instead of bumping (alias: --tag vX).
                   On beta a plain X.Y.Z becomes X.Y.Z-beta.N (next N); see version.sh --help
  --dry-run        build + sign + DMG locally; no notarization; the appcast change is
                   shown as a diff of a temp copy; no upload/commit/push; project.yml
                   and the pbxproj are restored afterwards. Tree/branch problems are only warnings.
  --no-notarize    skip notarization (only together with --dry-run or --no-upload)
  --no-upload      no R2 upload and no feed sync; commit + tag stay local (implies --no-push)
  --no-push        upload the DMG, commit + tag locally, but do not push or sync the feed
  --no-github-release
                   skip step 13 (run scripts/release/github-release.sh --version V later)
  -h, --help       show this help

Environment: see .env.release.example (loaded automatically when not on CI).
EOF
}

CHANNEL=""
BUMP=""
EXACT_VERSION=""
DRY_RUN=0
NOTARIZE=1
UPLOAD=1
PUSH=1
GH_RELEASE=1
while (($#)); do
  case "$1" in
    --channel) CHANNEL="${2:?--channel needs a value}"; shift 2 ;;
    --bump) BUMP="${2:?--bump needs a value}"; shift 2 ;;
    --version | --tag) EXACT_VERSION="${2:?$1 needs a value}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --no-notarize) NOTARIZE=0; shift ;;
    --no-upload) UPLOAD=0; shift ;;
    --no-push) PUSH=0; shift ;;
    --no-github-release) GH_RELEASE=0; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done
case "$CHANNEL" in stable | beta) ;; *) usage >&2; die "--channel stable|beta is required" ;; esac
if [[ -n "$EXACT_VERSION" ]]; then
  [[ -z "$BUMP" ]] || die "use either --bump or --version, not both"
  VERSION_ARGS=(--version "$EXACT_VERSION")
  TARGET_DESC="version $EXACT_VERSION"
else
  case "$BUMP" in patch | minor | major) ;; *) usage >&2; die "--bump patch|minor|major (or --version X) is required" ;; esac
  VERSION_ARGS=(--bump "$BUMP")
  TARGET_DESC="$BUMP"
fi

if ((DRY_RUN)); then
  NOTARIZE=0 UPLOAD=0 PUSH=0
fi
((UPLOAD)) || PUSH=0
if ((NOTARIZE == 0 && UPLOAD == 1)); then
  die "--no-notarize cannot be published: add --no-upload or use --dry-run"
fi

load_env_release
cd "$GRAPH_REPO_ROOT"

PBXPROJ_REL="Graph.xcodeproj/project.pbxproj"
PROJECT_YML_REL="project.yml"
APPCAST_REL="appcast.xml"
CHANGELOG_REL="CHANGELOG.md"
CHANGELOG="$GRAPH_REPO_ROOT/$CHANGELOG_REL"
WORK_CHANGELOG="$CHANGELOG"
NOTES_MD=""
GH_RELEASE_URL=""
STAGE="preflight"
BRANCH=""
VERSION=""
BUILD_NUMBER=""
TAG=""
DMG=""
DMG_URL=""
ED_SIGNATURE=""
WORK_APPCAST="$GRAPH_APPCAST"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/graph-release.XXXXXX")"
PBXPROJ_BACKUP="$TMP_DIR/project.pbxproj.orig"
PROJECT_YML_BACKUP="$TMP_DIR/project.yml.orig"
STARTED_AT="$(date +%s)"

# soft_fail MESSAGE — an error normally, a warning in --dry-run.
soft_fail() {
  if ((DRY_RUN)); then log_warn "$1 (ignored in --dry-run)"; else die "$1"; fi
}

push_cmd() { printf 'git push --atomic origin HEAD:refs/heads/%s refs/tags/%s' "$BRANCH" "$TAG"; }

# --- failure handling -----------------------------------------------------------

# shellcheck disable=SC2329  # invoked by the EXIT trap
on_exit() {
  local rc=$?
  set +e
  log_step_end
  if ((DRY_RUN)); then
    if [[ -f "$PBXPROJ_BACKUP" && -f "$PROJECT_YML_BACKUP" ]]; then
      cat "$PBXPROJ_BACKUP" >"$GRAPH_PBXPROJ" && cat "$PROJECT_YML_BACKUP" >"$GRAPH_PROJECT_YML" &&
        log_info "dry run: restored $PROJECT_YML_REL and $PBXPROJ_REL"
    fi
    rm -rf "$TMP_DIR"
    ((rc == 0)) || log_error "dry run failed during '$STAGE'"
    return
  fi
  rm -rf "$TMP_DIR"
  ((rc == 0)) && return

  local restore="git checkout -- $PROJECT_YML_REL $PBXPROJ_REL $APPCAST_REL $CHANGELOG_REL"
  {
    printf '\n'
    log_error "release failed during '$STAGE'${VERSION:+ (v$VERSION, build $BUILD_NUMBER)}"
    printf 'How to recover:\n'
    case "$STAGE" in
      preflight)
        printf '  Nothing was changed. Fix the problem above and run the script again.\n' ;;
      appcast-sync | version | build | dmg | sparkle-sign | notes | appcast)
        printf '  Nothing was published. Undo the local changes, fix the problem, re-run:\n'
        printf '    %s\n' "$restore" ;;
      upload)
        printf '  The DMG upload failed or could not be verified. Nothing references it yet.\n'
        printf '  Check: scripts/release/r2.sh exists releases/%s\n' "$(basename "${DMG:-Graph-$VERSION.dmg}")"
        printf '  If it exists, delete it in the Cloudflare dashboard (no feed points at it), then:\n'
        printf '    %s\n' "$restore"
        printf '  and run the release again.\n' ;;
      commit)
        printf '  The DMG is on R2 (%s). Finish by hand:\n' "$DMG_URL"
        printf '    git commit -m "chore(release): %s" -- %s %s %s %s\n' "$TAG" "$PROJECT_YML_REL" "$PBXPROJ_REL" "$APPCAST_REL" "$CHANGELOG_REL"
        printf '    git tag -a %s -m "Graph %s"\n' "$TAG" "$VERSION"
        printf '    %s\n' "$(push_cmd)"
        printf '    scripts/release/sync-appcast.sh\n'
        printf '    scripts/release/github-release.sh --version %s\n' "$VERSION" ;;
      push)
        printf '  Commit and tag %s exist locally; the DMG is on R2. Push, then publish the feed:\n' "$TAG"
        printf '    %s\n' "$(push_cmd)"
        printf '    scripts/release/sync-appcast.sh\n'
        printf '  If the push was rejected because %s moved: git pull --rebase (keep every <item>\n' "$BRANCH"
        printf '  in appcast.xml), re-point the tag (git tag -f -a %s -m "Graph %s"), push, sync.\n' "$TAG" "$VERSION"
        printf '  Branch protection on master blocks the CI token: allow the bot or push from a workstation.\n'
        printf '  Then: scripts/release/github-release.sh --version %s\n' "$VERSION" ;;
      sync)
        printf '  Everything is committed, tagged and pushed; only the feed is not published:\n'
        printf '    scripts/release/sync-appcast.sh\n'
        printf '    scripts/release/github-release.sh --version %s\n' "$VERSION" ;;
      github-release)
        printf '  The release is LIVE (DMG on R2, commit + tag pushed, feed published).\n'
        printf '  Only the GitHub Release is missing or incomplete. Re-run (safe to repeat):\n'
        printf '    scripts/release/github-release.sh --version %s --dmg %s\n' "$VERSION" "${DMG#"$GRAPH_REPO_ROOT"/}" ;;
      *)
        printf '  Inspect git status and the log above.\n' ;;
    esac
  } >&2
}
trap on_exit EXIT
trap 'exit 130' INT TERM

# --- 1. preflight -----------------------------------------------------------------

log_step "Preflight"
require_cmd git python3 xcodebuild xcrun codesign security ditto xattr plutil create-dmg hdiutil spctl curl
((UPLOAD)) && require_cmd aws md5
((DRY_RUN)) && log_warn "DRY RUN: nothing will be notarized, uploaded, committed or pushed"

BRANCH="$(git symbolic-ref --quiet --short HEAD || true)"
if [[ -z "$BRANCH" ]]; then
  soft_fail "HEAD is detached; check out master (or beta) first"
  BRANCH="$(git rev-parse --short HEAD)"
fi
if [[ "$CHANNEL" == "stable" && "$BRANCH" != "master" ]]; then
  soft_fail "stable releases are cut from master (current branch: $BRANCH)"
elif [[ "$CHANNEL" == "beta" && "$BRANCH" != "master" && "$BRANCH" != "beta" ]]; then
  soft_fail "beta releases are cut from master or beta (current branch: $BRANCH)"
fi

if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
  git status --short >&2
  soft_fail "the working tree is not clean (untracked files in synchronized folders would be built in)"
fi
if [[ "$(git rev-parse --is-shallow-repository)" == "true" ]]; then
  die "shallow clone: run 'git fetch --unshallow --tags' (CI: actions/checkout fetch-depth: 0)"
fi

log_info "fetching origin (branches + tags)"
if ! git fetch --quiet --tags origin; then
  soft_fail "git fetch origin failed"
fi
UPSTREAM="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)"
if [[ -z "$UPSTREAM" ]] && git rev-parse --verify --quiet "refs/remotes/origin/$BRANCH" >/dev/null; then
  UPSTREAM="origin/$BRANCH"
fi
if [[ -z "$UPSTREAM" ]]; then
  soft_fail "$BRANCH has no upstream on origin"
else
  BEHIND="$(git rev-list --count "HEAD..$UPSTREAM")"
  AHEAD="$(git rev-list --count "$UPSTREAM..HEAD")"
  ((BEHIND == 0)) || soft_fail "$BRANCH is $BEHIND commit(s) behind $UPSTREAM — pull first (appcast.xml must be the newest)"
  ((AHEAD == 0)) || log_warn "$BRANCH is $AHEAD commit(s) ahead of $UPSTREAM; they will be pushed with the release"
fi

BASE_URL="$(updates_base_url)"
if [[ -z "$BASE_URL" || "$BASE_URL" == "$GRAPH_PLACEHOLDER_BASE_URL" ]]; then
  if ((UPLOAD)); then
    die "GRAPH_UPDATES_BASE_URL is not set (public R2 domain, e.g. https://updates.<domain>)"
  fi
  BASE_URL="${BASE_URL:-$GRAPH_PLACEHOLDER_BASE_URL}"
  log_warn "GRAPH_UPDATES_BASE_URL not set; using $BASE_URL for the appcast item"
fi
export GRAPH_UPDATES_BASE_URL="$BASE_URL"
((UPLOAD)) && require_env R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET

# The build reads the committed pbxproj, people edit project.yml: they have to say the same thing.
DRIFT="$(project_settings_drift)"
[[ -z "$DRIFT" ]] || die "project.yml and the Xcode project disagree (run 'xcodegen generate' and commit):"$'\n'"$DRIFT"
if ! is_ci && command -v xcodegen >/dev/null 2>&1; then
  xcodeproj_in_sync || soft_fail "Graph.xcodeproj is not what 'xcodegen generate' produces from project.yml: run it and commit"
fi

# Build settings the app ships with (contract with the app target).
PROJECT_FEED_URL="$(yml_value GRAPH_UPDATE_FEED_URL)"
PROJECT_PUBLIC_KEY="$(yml_value SPARKLE_PUBLIC_ED_KEY)"
if [[ "$PROJECT_FEED_URL" != "$BASE_URL/appcast.xml" ]]; then
  soft_fail "build setting GRAPH_UPDATE_FEED_URL is '$PROJECT_FEED_URL', expected '$BASE_URL/appcast.xml'"
fi
if [[ -z "$PROJECT_PUBLIC_KEY" ]]; then
  soft_fail "build setting SPARKLE_PUBLIC_ED_KEY is empty (run scripts/release/sparkle-tool.sh generate_keys)"
fi

if is_ci && ((DRY_RUN)) && [[ -z "${SPARKLE_PRIVATE_KEY_PATH:-}" ]]; then
  log_warn "dry run without SPARKLE_PRIVATE_KEY: the update signature will be a placeholder"
elif is_ci; then
  require_env SPARKLE_PRIVATE_KEY_PATH
  ((NOTARIZE)) && require_env ASC_API_KEY_PATH ASC_API_KEY_ID ASC_API_ISSUER_ID
  SIGNING_PUBLIC_KEY="$(python3 -I "$GRAPH_APPCAST_PY" public-key --key-file "$SPARKLE_PRIVATE_KEY_PATH")" ||
    die "SPARKLE_PRIVATE_KEY is not a valid Sparkle private key"
elif [[ -n "${SPARKLE_PRIVATE_KEY_PATH:-}" ]]; then
  SIGNING_PUBLIC_KEY="$(python3 -I "$GRAPH_APPCAST_PY" public-key --key-file "$SPARKLE_PRIVATE_KEY_PATH")" ||
    die "SPARKLE_PRIVATE_KEY_PATH is not a valid Sparkle private key"
else
  SIGNING_PUBLIC_KEY="$("$SCRIPT_DIR/sparkle-tool.sh" generate_keys -p 2>/dev/null | tail -1 | tr -d '[:space:]' || true)"
  [[ "$SIGNING_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || SIGNING_PUBLIC_KEY=""
  [[ -n "$SIGNING_PUBLIC_KEY" ]] || soft_fail "no Sparkle EdDSA key in the login Keychain (scripts/release/sparkle-tool.sh generate_keys)"
fi
if [[ -n "${SIGNING_PUBLIC_KEY:-}" && -n "$PROJECT_PUBLIC_KEY" && "$SIGNING_PUBLIC_KEY" != "$PROJECT_PUBLIC_KEY" ]]; then
  soft_fail "the Sparkle signing key (public $SIGNING_PUBLIC_KEY) does not match SPARKLE_PUBLIC_ED_KEY in the project ($PROJECT_PUBLIC_KEY)"
fi

if ((NOTARIZE)) && ! is_ci && [[ -z "${ASC_API_KEY_PATH:-}" ]]; then
  log_info "checking notarytool keychain profile '${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE}'"
  xcrun notarytool history --keychain-profile "${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE}" >/dev/null 2>&1 ||
    die "notarytool profile '${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE}' is missing or invalid (xcrun notarytool store-credentials ${GRAPH_NOTARY_PROFILE:-$GRAPH_DEFAULT_NOTARY_PROFILE})"
fi

SIGN_SHA="$(resolve_sign_identity)"
if [[ "$SIGN_SHA" == "-" ]] && ! ((DRY_RUN)); then
  die "GRAPH_SIGN_IDENTITY=- (ad-hoc) is only for --dry-run; a release must be signed with Developer ID"
fi
export GRAPH_SIGN_IDENTITY="$SIGN_SHA" # pin for the sub-scripts (one warning, same cert everywhere)
if ((GH_RELEASE)); then
  # Step 13 runs after the release is live; check gh now so it cannot fail late for a
  # missing tool or login. CI passes GH_TOKEN (contents: write).
  if ! command -v gh >/dev/null 2>&1; then
    soft_fail "gh (GitHub CLI) is required for the GitHub Release step (brew install gh, or --no-github-release)"
  elif [[ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]] && ! gh auth status >/dev/null 2>&1; then
    soft_fail "gh is not authenticated (gh auth login; on CI set GH_TOKEN), or pass --no-github-release"
  fi
fi
[[ -f "$CHANGELOG" ]] || log_warn "$CHANGELOG_REL does not exist yet; it will be created"

log_ok "preflight passed: $CHANNEL/$TARGET_DESC from $BRANCH, signing as $(identity_name_for_sha "$SIGN_SHA")"

# --- 2. appcast sync ------------------------------------------------------------------

STAGE="appcast-sync"
log_step "Reconciling appcast.xml"
if ((DRY_RUN)); then
  WORK_APPCAST="$TMP_DIR/appcast.xml"
  cp "$GRAPH_APPCAST" "$WORK_APPCAST"
fi
for ref in origin/master origin/beta; do
  git rev-parse --verify --quiet "$ref" >/dev/null || continue
  [[ "$ref" == "$UPSTREAM" ]] && continue # already contained: we are not behind it
  if git cat-file -e "$ref:$APPCAST_REL" 2>/dev/null; then
    git show "$ref:$APPCAST_REL" >"$TMP_DIR/appcast-${ref##*/}.xml"
    python3 -I "$GRAPH_APPCAST_PY" --appcast "$WORK_APPCAST" merge "$TMP_DIR/appcast-${ref##*/}.xml" ||
      die "could not merge appcast items from $ref"
  fi
done
if [[ "$BASE_URL" != "$GRAPH_PLACEHOLDER_BASE_URL" ]]; then
  live="$TMP_DIR/appcast-live.xml"
  http_code="$(curl -s --max-time 30 -o "$live" -w '%{http_code}' "$BASE_URL/appcast.xml?ts=$STARTED_AT" || true)"
  if [[ "$http_code" == "200" ]]; then
    if ! python3 -I "$GRAPH_APPCAST_PY" --appcast "$WORK_APPCAST" merge --check "$live"; then
      soft_fail "the live feed at $BASE_URL/appcast.xml has items that are not in git — commit them first (git is the source of truth)"
    fi
  elif [[ "$http_code" == "404" ]]; then
    log_info "no live feed yet at $BASE_URL/appcast.xml (first release)"
  else
    soft_fail "could not read the live feed $BASE_URL/appcast.xml (HTTP ${http_code:-none})"
  fi
fi
python3 -I "$GRAPH_APPCAST_PY" --appcast "$WORK_APPCAST" validate --base-url "$BASE_URL" ||
  die "appcast.xml is invalid before the release; fix it first"

# --- 3. version ------------------------------------------------------------------------

STAGE="version"
log_step "Computing version"
cp "$GRAPH_PBXPROJ" "$PBXPROJ_BACKUP"
cp "$GRAPH_PROJECT_YML" "$PROJECT_YML_BACKUP"
version_out="$("$SCRIPT_DIR/version.sh" "${VERSION_ARGS[@]}" --channel "$CHANNEL" --write --appcast "$WORK_APPCAST")"
PREVIOUS_VERSION=""
while IFS='=' read -r key value; do
  case "$key" in
    version) VERSION="$value" ;;
    build_number) BUILD_NUMBER="$value" ;;
    previous_version) PREVIOUS_VERSION="$value" ;;
    tag) TAG="$value" ;;
  esac
done <<<"$version_out"
[[ -n "$VERSION" && -n "$BUILD_NUMBER" && -n "$TAG" ]] || die "version.sh returned no version"
if ! ((DRY_RUN)) && [[ -n "$(git ls-remote --tags origin "refs/tags/$TAG")" ]]; then
  die "tag $TAG already exists on origin"
fi
log_ok "$PREVIOUS_VERSION -> $VERSION (build $BUILD_NUMBER, tag $TAG)"

# --- 4. build --------------------------------------------------------------------------

STAGE="build"
build_args=(--expect-version "$VERSION" --expect-build "$BUILD_NUMBER")
((DRY_RUN)) && build_args+=(--allow-placeholders)
"$SCRIPT_DIR/build.sh" "${build_args[@]}" >/dev/null

# --- 5. dmg ----------------------------------------------------------------------------

STAGE="dmg"
dmg_args=(--version "$VERSION")
((NOTARIZE)) || dmg_args+=(--no-notarize)
DMG="$("$SCRIPT_DIR/dmg.sh" "${dmg_args[@]}" | sed -n 's/^dmg=//p')"
[[ -f "$DMG" ]] || die "dmg.sh did not produce a DMG"
DMG_NAME="$(basename "$DMG")"
DMG_URL="$BASE_URL/releases/$DMG_NAME"

# --- 6. sparkle-sign -------------------------------------------------------------------

STAGE="sparkle-sign"
log_step "EdDSA signature"
LENGTH=""
if ((DRY_RUN)) && is_ci && [[ -z "${SPARKLE_PRIVATE_KEY_PATH:-}" ]]; then
  log_warn "dry run without a Sparkle key: using a placeholder signature for the appcast preview"
  ED_SIGNATURE="$(python3 -I -c 'import base64; print(base64.b64encode(bytes(64)).decode())')"
  LENGTH="$(file_size "$DMG")"
elif sign_out="$("$SCRIPT_DIR/sparkle-sign.sh" "$DMG" --app "$GRAPH_APP_PATH")"; then
  ED_SIGNATURE="$(sed -n 's/^ed_signature=//p' <<<"$sign_out")"
  LENGTH="$(sed -n 's/^length=//p' <<<"$sign_out")"
elif ((DRY_RUN)); then
  log_warn "dry run: Sparkle signing failed; using a placeholder signature for the appcast preview"
  ED_SIGNATURE="$(python3 -I -c 'import base64; print(base64.b64encode(bytes(64)).decode())')"
  LENGTH="$(file_size "$DMG")"
else
  die "Sparkle signing failed"
fi
[[ -n "$ED_SIGNATURE" && -n "$LENGTH" ]] || die "EdDSA signature is empty — refusing to continue"

# --- 7. notes --------------------------------------------------------------------------

STAGE="notes"
log_step "Release notes"
NOTES_HTML="$GRAPH_BUILD_DIR/release-notes-$VERSION.html"
NOTES_MD="$GRAPH_BUILD_DIR/release-notes-$VERSION.md"
python3 -I "$GRAPH_APPCAST_PY" notes --version "$VERSION" --repo "$GRAPH_REPO_ROOT" --out "$NOTES_HTML"
python3 -I "$GRAPH_APPCAST_PY" notes-md --version "$VERSION" --repo "$GRAPH_REPO_ROOT" --out "$NOTES_MD"
if ((DRY_RUN)); then
  WORK_CHANGELOG="$TMP_DIR/CHANGELOG.md"
  if [[ -f "$CHANGELOG" ]]; then cp "$CHANGELOG" "$WORK_CHANGELOG"; else : >"$WORK_CHANGELOG"; fi
fi
python3 -I "$GRAPH_APPCAST_PY" changelog --file "$WORK_CHANGELOG" --version "$VERSION" --notes "$NOTES_MD"
if ((DRY_RUN)); then
  log_info "$CHANGELOG_REL change (preview on a temp copy):"
  if [[ -f "$CHANGELOG" ]]; then
    git --no-pager diff --no-index --color=auto -- "$CHANGELOG" "$WORK_CHANGELOG" >&2 || true
  else
    cat "$WORK_CHANGELOG" >&2
  fi
fi

# --- 8. appcast ------------------------------------------------------------------------

STAGE="appcast"
log_step "Updating appcast"
python3 -I "$GRAPH_APPCAST_PY" --appcast "$WORK_APPCAST" add \
  --version "$VERSION" \
  --build "$BUILD_NUMBER" \
  --url "$DMG_URL" \
  --length "$LENGTH" \
  --ed-signature "$ED_SIGNATURE" \
  --channel "$CHANNEL" \
  --app "$GRAPH_APP_PATH" \
  --notes-html "$NOTES_HTML" \
  --base-url "$BASE_URL"
python3 -I "$GRAPH_APPCAST_PY" --appcast "$WORK_APPCAST" validate --base-url "$BASE_URL"

if ((DRY_RUN)); then
  log_info "appcast.xml change (preview on a temp copy):"
  git --no-pager diff --no-index --color=auto -- "$GRAPH_APPCAST" "$WORK_APPCAST" >&2 || true
fi

# --- 9. upload -------------------------------------------------------------------------

if ((UPLOAD)); then
  STAGE="upload"
  log_step "Uploading DMG to R2"
  "$SCRIPT_DIR/r2.sh" upload-dmg "$DMG" >/dev/null
fi

# --- 10. commit + tag ------------------------------------------------------------------

if ! ((DRY_RUN)); then
  STAGE="commit"
  log_step "Commit and tag"
  git add -- "$PROJECT_YML_REL" "$PBXPROJ_REL" "$APPCAST_REL" "$CHANGELOG_REL"
  git commit --quiet -m "chore(release): $TAG" -- "$PROJECT_YML_REL" "$PBXPROJ_REL" "$APPCAST_REL" "$CHANGELOG_REL"
  git tag -a "$TAG" -m "Graph $VERSION"
  log_ok "committed $(git rev-parse --short HEAD) and tagged $TAG"
fi

# --- 11. push --------------------------------------------------------------------------

if ((PUSH)); then
  STAGE="push"
  log_step "Pushing"
  git push --atomic origin "HEAD:refs/heads/$BRANCH" "refs/tags/$TAG"
fi

# --- 12. publish the feed (last) -------------------------------------------------------

if ((PUSH)); then
  STAGE="sync"
  log_step "Publishing appcast.xml"
  "$SCRIPT_DIR/sync-appcast.sh"
fi

# --- 13. GitHub Release (after the release is live) -------------------------------------

if ((GH_RELEASE)); then
  if ((DRY_RUN)); then
    log_step "GitHub Release (preview)"
    "$SCRIPT_DIR/github-release.sh" --version "$VERSION" --dmg "$DMG" --notes "$NOTES_MD" \
      --appcast "$WORK_APPCAST" --dry-run || log_warn "GitHub Release preview failed"
  elif ((PUSH)); then
    STAGE="github-release"
    GH_RELEASE_URL="$("$SCRIPT_DIR/github-release.sh" --version "$VERSION" --dmg "$DMG" --notes "$NOTES_MD")"
  fi
fi

STAGE="done"
log_step_end

# --- summary ---------------------------------------------------------------------------

elapsed=$(($(date +%s) - STARTED_AT))
mode="published"
((DRY_RUN)) && mode="dry run"
((DRY_RUN == 0 && UPLOAD == 0)) && mode="local only (not uploaded)"
((DRY_RUN == 0 && UPLOAD == 1 && PUSH == 0)) && mode="uploaded, not pushed"

summary="$(
  printf 'Graph %s — %s\n' "$VERSION" "$mode"
  printf '  channel      %s\n' "$CHANNEL"
  printf '  version      %s -> %s\n' "$PREVIOUS_VERSION" "$VERSION"
  printf '  build        %s\n' "$BUILD_NUMBER"
  printf '  tag          %s%s\n' "$TAG" "$( ((DRY_RUN)) && printf ' (not created)')"
  printf '  branch       %s\n' "$BRANCH"
  printf '  dmg          %s (%s bytes%s)\n' "${DMG#"$GRAPH_REPO_ROOT"/}" "$LENGTH" "$( ((NOTARIZE)) && printf ', notarized' || printf ', NOT notarized')"
  printf '  dmg url      %s\n' "$DMG_URL"
  printf '  feed         %s/appcast.xml\n' "$BASE_URL"
  printf '  notes        %s\n' "${NOTES_HTML#"$GRAPH_REPO_ROOT"/}"
  printf '  changelog    %s%s\n' "$CHANGELOG_REL" "$( ((DRY_RUN)) && printf ' (not touched)')"
  if ((GH_RELEASE)); then
    printf '  gh release   %s\n' "${GH_RELEASE_URL:-not created}"
  fi
  printf '  took         %dm%02ds\n' $((elapsed / 60)) $((elapsed % 60))
  if ((DRY_RUN)); then
    printf '\n  %s and %s were restored; appcast.xml and %s were not touched.\n' "$PROJECT_YML_REL" "$PBXPROJ_REL" "$CHANGELOG_REL"
  elif ((UPLOAD == 0)); then
    printf '\nNext steps (in order):\n'
    printf '  scripts/release/r2.sh upload-dmg %s\n' "${DMG#"$GRAPH_REPO_ROOT"/}"
    printf '  %s\n' "$(push_cmd)"
    printf '  scripts/release/sync-appcast.sh\n'
    printf '  scripts/release/github-release.sh --version %s\n' "$VERSION"
  elif ((PUSH == 0)); then
    printf '\nNext steps (in order):\n'
    printf '  %s\n' "$(push_cmd)"
    printf '  scripts/release/sync-appcast.sh\n'
    printf '  scripts/release/github-release.sh --version %s\n' "$VERSION"
  fi
)"
printf '\n%s\n' "$summary" >&2

if is_ci; then
  [[ -n "${GITHUB_OUTPUT:-}" ]] && {
    printf 'version=%s\n' "$VERSION"
    printf 'build_number=%s\n' "$BUILD_NUMBER"
    printf 'tag=%s\n' "$TAG"
    printf 'dmg=%s\n' "$DMG"
    printf 'github_release_url=%s\n' "$GH_RELEASE_URL"
  } >>"$GITHUB_OUTPUT"
  # shellcheck disable=SC2016  # literal markdown fence
  [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && printf '```\n%s\n```\n' "$summary" >>"$GITHUB_STEP_SUMMARY"
fi
exit 0
