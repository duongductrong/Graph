#!/usr/bin/env bash
# sync-appcast.sh — publish the committed appcast.xml to the updates branch (also the rollback path).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/sync-appcast.sh

Validates the repo-root appcast.xml and commits it to the updates branch of GRAPH_RELEASES_REPO,
which is the feed installed copies read. The source branch/tag are pushed before this runs.
Refuses when appcast.xml has uncommitted changes: what users receive must be
exactly what is in git. Warns when the commit is not pushed yet.

Rollback:
  git revert <release commit>     # or edit out the bad <item> and commit
  git push
  scripts/release/sync-appcast.sh
Never delete a published DMG — clients that already saw the item may still
be downloading it.
EOF
}

case "${1:-}" in
  -h | --help) usage; exit 0 ;;
  "") ;;
  *) usage >&2; die "unknown argument: $1" ;;
esac

load_env_release
require_cmd git gh curl python3 base64
cd "$GRAPH_REPO_ROOT"

git ls-files --error-unmatch appcast.xml >/dev/null 2>&1 || die "appcast.xml is not tracked by git"
if [[ -n "$(git status --porcelain -- appcast.xml)" ]]; then
  die "appcast.xml has uncommitted changes — commit (or discard) them first: what is published must be in git"
fi

branch="$(git symbolic-ref --quiet --short HEAD || echo "(detached)")"
if upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"; then
  ahead="$(git rev-list --count "$upstream..HEAD" -- appcast.xml)"
  if [[ "$ahead" != 0 ]]; then
    log_warn "appcast.xml changes on $branch are not pushed to $upstream yet — push them so git stays the source of truth"
  fi
else
  log_warn "$branch has no upstream branch; make sure this appcast.xml is pushed"
fi

python3 -I "$GRAPH_APPCAST_PY" --appcast "$GRAPH_APPCAST" validate \
  --base-url "$GRAPH_DOWNLOAD_BASE_URL" --feed-url "$GRAPH_FEED_URL" || die "appcast is invalid — not publishing"

# The feed must never point at a file that is not there.
while IFS=$'\t' read -r channel version build url; do
  [[ -n "$url" ]] || continue
  log_info "newest $channel item: $version ($build)"
  curl -sfIL --max-time 60 --retry 3 -o /dev/null "$url" || die "not publicly reachable: $url"
done < <(python3 -I "$GRAPH_APPCAST_PY" --appcast "$GRAPH_APPCAST" latest)

tmp="$(mktemp -d "${TMPDIR:-/tmp}/graph-appcast.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
# First release: create the feed branch only after the DMG is reachable. It starts from the
# pushed source commit, then later updates touch only this branch.
if ! gh api "repos/$GRAPH_RELEASES_REPO/git/ref/heads/$GRAPH_RELEASES_BRANCH" >/dev/null 2>&1; then
  source_sha="$(git rev-parse HEAD)"
  remote_sha="$(gh api "repos/$GRAPH_RELEASES_REPO/git/ref/heads/$branch" --jq .object.sha)"
  [[ "$source_sha" == "$remote_sha" ]] || die "source branch was not pushed before feed publication"
  gh api --method POST "repos/$GRAPH_RELEASES_REPO/git/refs" \
    -f ref="refs/heads/$GRAPH_RELEASES_BRANCH" -f sha="$source_sha" >/dev/null ||
    die "could not create $GRAPH_RELEASES_BRANCH feed branch"
fi
endpoint="repos/$GRAPH_RELEASES_REPO/contents/appcast.xml"
if live_feed "$tmp/current.xml" && cmp -s "$tmp/current.xml" "$GRAPH_APPCAST"; then
  log_ok "feed already matches committed appcast.xml: $GRAPH_FEED_URL"
  exit 0
fi
# Replacing a file needs the blob SHA of the current one; a new file has none.
sha="$(gh api "$endpoint?ref=$GRAPH_RELEASES_BRANCH" --jq .sha 2>/dev/null)" || sha=""
log_info "publishing appcast.xml from $(git rev-parse --short HEAD) ($branch)"
python3 -I - "$GRAPH_APPCAST" "$GRAPH_RELEASES_BRANCH" "$sha" >"$tmp/body.json" <<'PY'
import base64, json, sys
path, branch, sha = sys.argv[1:]
with open(path, "rb") as fh:
    body = {"message": "Update appcast.xml", "branch": branch, "content": base64.b64encode(fh.read()).decode()}
if sha:
    body["sha"] = sha
print(json.dumps(body))
PY
gh api --method PUT "$endpoint" --input "$tmp/body.json" >/dev/null || die "appcast upload failed"
live_feed "$tmp/live.xml" && cmp -s "$tmp/live.xml" "$GRAPH_APPCAST" ||
  die "the published appcast does not match the local file"
log_ok "published: $GRAPH_FEED_URL"
