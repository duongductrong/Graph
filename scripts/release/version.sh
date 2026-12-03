#!/usr/bin/env bash
# version.sh — compute (and optionally write) the next Graph version + build number.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/version.sh --bump patch|minor|major --channel stable|beta
                                  [--write] [--project-yml PATH] [--pbxproj PATH] [--appcast PATH]
       scripts/release/version.sh --version X.Y.Z[-beta.N] --channel stable|beta [--write] ...
       scripts/release/version.sh --current [--project-yml PATH]

Computes the next MARKETING_VERSION and CURRENT_PROJECT_VERSION.

Version rules:
  current stable  + stable  -> bump per type            1.0      + patch -> 1.0.1
  current stable  + beta    -> bump, then -beta.N       1.0.1    + minor -> 1.1.0-beta.1
  current beta    + beta    -> keep base, next N        1.1.0-beta.1 + patch -> 1.1.0-beta.2
  current beta    + stable  -> strip suffix (promote)   1.1.0-beta.2 + patch -> 1.1.0
  A pre-release base is only bumped when the bump type outranks it:
    1.1.0-beta.2 + minor -> 1.1.0      1.1.0-beta.2 + major -> 2.0.0
  N = (highest existing tag v<base>-beta.N) + 1. "1.0" is read as "1.0.0".

Exact version (--version / --tag; --bump is ignored):
  stable + X.Y.Z          -> X.Y.Z                    --version 1.0.0
  beta   + X.Y.Z          -> X.Y.Z-beta.N (next N)    --version 1.0.0  -> 1.0.0-beta.1
  beta   + X.Y.Z-beta.N   -> exactly that             --tag v1.0.0-beta.3
  A leading "v" is accepted. Refused: a -beta.N version on stable, a version whose tag
  exists, and a version lower (semver) than the highest released v* tag.

Build number (global monotonic counter shared by both channels):
  max(CURRENT_PROJECT_VERSION in project.yml, max sparkle:version in appcast,
      CURRENT_PROJECT_VERSION at every v* tag) + 1
  (the tag term keeps the counter monotonic even if a release commit is reverted)

Options:
  --bump TYPE       patch | minor | major (default: patch)
  --channel NAME    stable | beta (default: stable)
  --version X       exact version instead of a bump (alias: --tag vX); see above
  --write           rewrite MARKETING_VERSION / CURRENT_PROJECT_VERSION in
                    project.yml and the pbxproj (otherwise only prints)
  --project-yml P   XcodeGen spec to read/write (default: project.yml)
  --pbxproj PATH    pbxproj to write (default: Graph.xcodeproj/project.pbxproj)
  --appcast PATH    appcast to read the max build from (default: appcast.xml)
  --repo DIR        git repository to read v* tags from (default: this repo)
  --current         print the current version/build and exit
  -h, --help        show this help

Output (stdout, key=value):
  version, previous_version, build_number, previous_build, channel, tag
EOF
}

BUMP="patch"
CHANNEL="stable"
WRITE=0
CURRENT_ONLY=0
EXACT=""
PROJECT_YML="$GRAPH_PROJECT_YML"
PBXPROJ="$GRAPH_PBXPROJ"
APPCAST="$GRAPH_APPCAST"
REPO="$GRAPH_REPO_ROOT"

while (($#)); do
  case "$1" in
    --bump) BUMP="${2:?--bump needs a value}"; shift 2 ;;
    --channel) CHANNEL="${2:?--channel needs a value}"; shift 2 ;;
    --version | --tag) EXACT="${2:?$1 needs a value}"; shift 2 ;;
    --write) WRITE=1; shift ;;
    --project-yml) PROJECT_YML="${2:?--project-yml needs a path}"; shift 2 ;;
    --pbxproj) PBXPROJ="${2:?--pbxproj needs a path}"; shift 2 ;;
    --appcast) APPCAST="${2:?--appcast needs a path}"; shift 2 ;;
    --repo) REPO="${2:?--repo needs a path}"; shift 2 ;;
    --current) CURRENT_ONLY=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

case "$BUMP" in patch | minor | major) ;; *) die "invalid --bump '$BUMP' (patch|minor|major)" ;; esac
case "$CHANNEL" in stable | beta) ;; *) die "invalid --channel '$CHANNEL' (stable|beta)" ;; esac
[[ -f "$PROJECT_YML" ]] || die "project.yml not found: $PROJECT_YML"

# --- read current values ----------------------------------------------------

read_single_value() {
  local key="$1" values count
  values="$(yml_value "$key" "$PROJECT_YML")"
  count="$(printf '%s' "$values" | grep -c . || true)"
  if [[ "$count" == 0 ]]; then
    die "$key not found in $PROJECT_YML (keep it as a quoted string)"
  elif [[ "$count" != 1 ]]; then
    die "$key is set to different values in $PROJECT_YML: $(tr '\n' ' ' <<<"$values")"
  fi
  printf '%s' "$values"
}

CURRENT_VERSION="$(read_single_value MARKETING_VERSION)"
CURRENT_BUILD="$(read_single_value CURRENT_PROJECT_VERSION)"

[[ "$CURRENT_VERSION" =~ ^([0-9]+)(\.([0-9]+))?(\.([0-9]+))?(-beta\.([0-9]+))?$ ]] ||
  die "unsupported MARKETING_VERSION '$CURRENT_VERSION' (expected X[.Y[.Z]][-beta.N])"
MAJOR="${BASH_REMATCH[1]}"
MINOR="${BASH_REMATCH[3]:-0}"
PATCH="${BASH_REMATCH[5]:-0}"
IS_PRERELEASE=0
CURRENT_BETA_N=0
if [[ -n "${BASH_REMATCH[6]}" ]]; then
  IS_PRERELEASE=1
  CURRENT_BETA_N=$((10#${BASH_REMATCH[7]}))
fi
CURRENT_BASE="${CURRENT_VERSION%%-*}"
MAJOR=$((10#$MAJOR)) MINOR=$((10#$MINOR)) PATCH=$((10#$PATCH))

[[ "$CURRENT_BUILD" =~ ^[0-9]+$ ]] || die "CURRENT_PROJECT_VERSION '$CURRENT_BUILD' must be an integer"

if ((CURRENT_ONLY)); then
  printf 'version=%s\nbuild_number=%s\n' "$CURRENT_VERSION" "$CURRENT_BUILD"
  exit 0
fi

# --- next marketing version ------------------------------------------------

bump_base() {
  case "$BUMP" in
    major) MAJOR=$((MAJOR + 1)) MINOR=0 PATCH=0 ;;
    minor) MINOR=$((MINOR + 1)) PATCH=0 ;;
    patch) PATCH=$((PATCH + 1)) ;;
  esac
}

# A pre-release X.Y.Z already stands for the next release: keep it unless the
# bump type outranks it.
bump_prerelease_base() {
  case "$BUMP" in
    major) if ((MINOR != 0 || PATCH != 0)); then bump_base; fi ;;
    minor) if ((PATCH != 0)); then bump_base; fi ;;
    patch) ;;
  esac
}

# N = max(existing tags v<base>-beta.N, current pbxproj N when on the same
# base) + 1, so an untagged local beta never gets its number reused.
next_beta_number() {
  local base="$1" last
  if [[ "$(git -C "$REPO" rev-parse --is-shallow-repository 2>/dev/null)" == "true" ]]; then
    die "shallow clone: beta numbers come from tags, fetch full history first (git fetch --unshallow --tags)"
  fi
  last="$(git -C "$REPO" tag -l "v${base}-beta.*" |
    sed -nE 's/^v.*-beta\.([0-9]+)$/\1/p' | sort -n | tail -1)"
  last=$((10#${last:-0}))
  if ((IS_PRERELEASE)) && [[ "$CURRENT_BASE" == "$base" ]] && ((CURRENT_BETA_N > last)); then
    last=$CURRENT_BETA_N
  fi
  echo $((last + 1))
}

# semver_lt A B — true when A < B (X.Y.Z-beta.N sorts before X.Y.Z).
semver_lt() {
  python3 -I -c '
import re, sys
def key(v):
    m = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?$", v)
    a, b, c, n = m.groups()
    return (int(a), int(b), int(c), 0 if n else 1, int(n or 0))
sys.exit(0 if key(sys.argv[1]) < key(sys.argv[2]) else 1)
' "$1" "$2"
}

if [[ -n "$EXACT" ]]; then
  EXACT="${EXACT#v}"
  [[ "$EXACT" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)(-beta\.([1-9][0-9]*))?$ ]] ||
    die "invalid --version '$EXACT' (expected X.Y.Z or X.Y.Z-beta.N, optional leading v)"
  if [[ "$CHANNEL" == "stable" && -n "${BASH_REMATCH[4]}" ]]; then
    die "$EXACT is a beta version; publish it with --channel beta (stable versions are X.Y.Z)"
  fi
  if [[ "$CHANNEL" == "beta" && -z "${BASH_REMATCH[4]}" ]]; then
    NEW_VERSION="${EXACT}-beta.$(next_beta_number "$EXACT")"
    log_info "beta channel: $EXACT -> $NEW_VERSION (beta versions always carry -beta.N; tag v$EXACT stays free for the stable release)"
  else
    NEW_VERSION="$EXACT"
  fi
  # never go backwards: compare with the highest released tag
  HIGHEST=""
  while IFS= read -r t; do
    v="${t#v}"
    [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || continue
    if [[ -z "$HIGHEST" ]] || semver_lt "$HIGHEST" "$v"; then HIGHEST="$v"; fi
  done < <(git -C "$REPO" tag -l 'v[0-9]*')
  if [[ -n "$HIGHEST" ]] && semver_lt "$NEW_VERSION" "$HIGHEST"; then
    die "$NEW_VERSION is lower than the highest released version $HIGHEST"
  fi
else
  if ((IS_PRERELEASE)); then
    bump_prerelease_base
  else
    bump_base
  fi
  NEW_BASE="${MAJOR}.${MINOR}.${PATCH}"

  if [[ "$CHANNEL" == "stable" ]]; then
    NEW_VERSION="$NEW_BASE"
  else
    NEW_VERSION="${NEW_BASE}-beta.$(next_beta_number "$NEW_BASE")"
  fi
fi
TAG="v${NEW_VERSION}"

if git -C "$REPO" rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  die "tag $TAG already exists — this version was already released"
fi

# --- next build number -----------------------------------------------------

APPCAST_MAX=0
if [[ -f "$APPCAST" ]]; then
  APPCAST_MAX="$(python3 -I "$GRAPH_APPCAST_PY" --appcast "$APPCAST" max-build)"
fi
[[ "$APPCAST_MAX" =~ ^[0-9]+$ ]] || die "could not read the max build from $APPCAST"
MAX_BUILD=$((10#$CURRENT_BUILD > 10#$APPCAST_MAX ? 10#$CURRENT_BUILD : 10#$APPCAST_MAX))

TAG_MAX=0
while IFS= read -r t; do
  [[ -n "$t" ]] || continue
  b="$(git -C "$REPO" show "$t:project.yml" 2>/dev/null |
    sed -nE 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*"?([0-9]+)"?.*/\1/p' | sort -n | tail -1 || true)"
  if [[ -n "$b" ]] && ((10#$b > TAG_MAX)); then TAG_MAX=$((10#$b)); fi
done < <(git -C "$REPO" tag -l 'v[0-9]*')
((TAG_MAX > MAX_BUILD)) && MAX_BUILD=$TAG_MAX
NEW_BUILD=$((MAX_BUILD + 1))

# --- write -----------------------------------------------------------------

if ((WRITE)); then
  [[ -f "$PBXPROJ" ]] || die "pbxproj not found: $PBXPROJ"
  set_project_setting MARKETING_VERSION "$NEW_VERSION" "$PROJECT_YML" "$PBXPROJ"
  set_project_setting CURRENT_PROJECT_VERSION "$NEW_BUILD" "$PROJECT_YML" "$PBXPROJ"
  log_ok "wrote $NEW_VERSION ($NEW_BUILD) to project.yml and the Xcode project"
fi

printf 'version=%s\n' "$NEW_VERSION"
printf 'previous_version=%s\n' "$CURRENT_VERSION"
printf 'build_number=%s\n' "$NEW_BUILD"
printf 'previous_build=%s\n' "$CURRENT_BUILD"
printf 'channel=%s\n' "$CHANNEL"
printf 'tag=%s\n' "$TAG"
