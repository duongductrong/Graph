#!/usr/bin/env bash
# sync-appcast.sh — publish the committed appcast.xml to R2 (also the rollback path).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/sync-appcast.sh

Validates the repo-root appcast.xml and uploads it to R2 as appcast.xml.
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

require_cmd git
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

log_info "publishing appcast.xml from $(git rev-parse --short HEAD) ($branch)"
exec "$SCRIPT_DIR/r2.sh" sync-appcast "$GRAPH_APPCAST"
