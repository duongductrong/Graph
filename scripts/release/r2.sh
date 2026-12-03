#!/usr/bin/env bash
# r2.sh — upload release artifacts to Cloudflare R2 (S3 API via the AWS CLI).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR source=lib.sh
source "$SCRIPT_DIR/lib.sh"

usage() {
  cat <<'EOF'
Usage: scripts/release/r2.sh upload-dmg <file>
       scripts/release/r2.sh sync-appcast [<appcast.xml>]
       scripts/release/r2.sh exists <key>

upload-dmg     Upload build/release/Graph-<version>.dmg to releases/Graph-<version>.dmg
               (Content-Type application/x-apple-diskimage,
               Cache-Control "public, max-age=31536000, immutable").
               Refuses to overwrite an existing key — published DMGs are immutable.
               Then checks the stored ETag against the local MD5 and that
               $GRAPH_UPDATES_BASE_URL/releases/<name> answers HTTP 200 with the right size.
sync-appcast   Validate, check that the newest stable/beta DMGs referenced by the
               feed are publicly reachable, then upload as appcast.xml
               (Content-Type application/xml, Cache-Control "no-cache, max-age=60").
exists         Exit 0 when the key exists in the bucket, 1 when it does not.

Environment (from .env.release locally, secrets/vars on CI):
  R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, R2_BUCKET,
  GRAPH_UPDATES_BASE_URL (public custom domain, e.g. https://updates.example.com)
EOF
}

load_env_release

r2_setup() {
  require_cmd aws curl python3 md5
  require_env R2_ACCOUNT_ID R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET GRAPH_UPDATES_BASE_URL
  R2_ENDPOINT="https://${R2_ACCOUNT_ID}.r2.cloudflarestorage.com"
  BASE_URL="$(updates_base_url)"
  [[ "$BASE_URL" == https://* ]] || die "GRAPH_UPDATES_BASE_URL must be an https URL"
  [[ "$BASE_URL" != "$GRAPH_PLACEHOLDER_BASE_URL" ]] || die "GRAPH_UPDATES_BASE_URL is still the example.com placeholder"

  # Use only the R2 token: ignore any AWS profile / SSO / instance credentials.
  unset AWS_PROFILE AWS_SESSION_TOKEN AWS_SECURITY_TOKEN AWS_DEFAULT_PROFILE
  export AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID"
  export AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY"
  export AWS_REGION=auto AWS_DEFAULT_REGION=auto
  export AWS_EC2_METADATA_DISABLED=true
  export AWS_PAGER=""
  export AWS_CONFIG_FILE=/dev/null AWS_SHARED_CREDENTIALS_FILE=/dev/null
  # Newer CLIs (>= 2.23) send CRC checksum headers by default; R2 rejects some of them.
  export AWS_REQUEST_CHECKSUM_CALCULATION=when_required
  export AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
}

s3api() {
  aws --endpoint-url "$R2_ENDPOINT" --region auto --no-cli-pager --output json s3api "$@"
}

# key_exists KEY -> 0 exists, 1 missing; dies on any other error (auth, network).
key_exists() {
  local key="$1" err
  if err="$(s3api head-object --bucket "$R2_BUCKET" --key "$key" 2>&1 >/dev/null)"; then
    return 0
  fi
  if grep -qE '404|Not Found|NoSuchKey' <<<"$err"; then
    return 1
  fi
  die "head-object $key failed: $err"
}

remote_etag() {
  s3api head-object --bucket "$R2_BUCKET" --key "$1" --query ETag --output text | tr -d '"'
}

# public_check URL [expected_length] — HEAD must return 200 (retries for propagation).
public_check() {
  local url="$1" expected="${2:-}" attempt headers code length
  for attempt in 1 2 3 4 5; do
    headers="$(curl -sI --max-time 30 -w '%{http_code}' "$url" 2>/dev/null || true)"
    code="${headers: -3}"
    if [[ "$code" == "200" ]]; then
      length="$(tr -d '\r' <<<"$headers" | awk -F': ' 'tolower($1) == "content-length" {print $2}' | tail -1)"
      if [[ -n "$expected" && -n "$length" && "$length" != "$expected" ]]; then
        die "$url is served with Content-Length $length, expected $expected"
      fi
      log_ok "public URL answers 200: $url"
      return 0
    fi
    log_warn "HEAD $url -> ${code:-no response} (attempt $attempt/5)"
    sleep $((attempt * 3))
  done
  die "$url is not publicly reachable (check the bucket's custom domain / public access)"
}

cmd_upload_dmg() {
  local file="${1:-}"
  [[ -n "$file" ]] || die "usage: r2.sh upload-dmg <file>"
  [[ -f "$file" ]] || die "file not found: $file"
  local name
  name="$(basename "$file")"
  [[ "$name" =~ ^${GRAPH_DMG_PREFIX}-[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?\.dmg$ ]] ||
    die "refusing to upload '$name': expected ${GRAPH_DMG_PREFIX}-X.Y.Z[-beta.N].dmg"
  r2_setup
  local key="releases/$name" size md5_local etag
  size="$(file_size "$file")"
  md5_local="$(md5 -q "$file")"

  if key_exists "$key"; then
    die "$key already exists in bucket $R2_BUCKET — published DMGs are immutable; bump the version instead of overwriting"
  fi

  log_info "uploading $name ($size bytes) to r2://$R2_BUCKET/$key"
  s3api put-object \
    --bucket "$R2_BUCKET" \
    --key "$key" \
    --body "$file" \
    --content-type "application/x-apple-diskimage" \
    --cache-control "public, max-age=31536000, immutable" >/dev/null ||
    die "upload failed for $key"

  etag="$(remote_etag "$key")"
  if [[ "$etag" != "$md5_local" ]]; then
    die "uploaded object ETag ($etag) does not match the local MD5 ($md5_local) — the upload is corrupt"
  fi
  log_ok "stored r2://$R2_BUCKET/$key (md5 $md5_local)"
  public_check "$BASE_URL/$key" "$size"
  printf 'url=%s\n' "$BASE_URL/$key"
}

cmd_sync_appcast() {
  local file="${1:-$GRAPH_APPCAST}"
  [[ -f "$file" ]] || die "appcast not found: $file"
  r2_setup
  python3 -I "$GRAPH_APPCAST_PY" --appcast "$file" validate --base-url "$BASE_URL" ||
    die "appcast is invalid — not uploading"

  # The feed must never point at a file that is not there.
  local channel version build url
  while IFS=$'\t' read -r channel version build url; do
    [[ -n "$url" ]] || continue
    log_info "newest $channel item: $version ($build)"
    public_check "$url"
  done < <(python3 -I "$GRAPH_APPCAST_PY" --appcast "$file" latest)

  log_info "uploading appcast.xml to r2://$R2_BUCKET/appcast.xml"
  s3api put-object \
    --bucket "$R2_BUCKET" \
    --key "appcast.xml" \
    --body "$file" \
    --content-type "application/xml" \
    --cache-control "no-cache, max-age=60" >/dev/null ||
    die "appcast upload failed"

  local etag md5_local
  etag="$(remote_etag appcast.xml)"
  md5_local="$(md5 -q "$file")"
  [[ "$etag" == "$md5_local" ]] || die "stored appcast ETag ($etag) does not match the local file ($md5_local)"
  log_ok "stored r2://$R2_BUCKET/appcast.xml"

  # Read back through the public domain (cache-busting query) and compare bytes.
  local served
  served="$(mktemp "${TMPDIR:-/tmp}/graph-appcast.XXXXXX")"
  if curl -sf --max-time 30 -o "$served" "$BASE_URL/appcast.xml?v=$md5_local"; then
    if cmp -s "$served" "$file"; then
      log_ok "public feed matches: $BASE_URL/appcast.xml"
    else
      log_warn "the public feed differs from the uploaded file (edge cache?); it should converge within 60s"
    fi
  else
    log_warn "could not read back $BASE_URL/appcast.xml"
  fi
  rm -f "$served"
}

cmd_exists() {
  [[ -n "${1:-}" ]] || die "usage: r2.sh exists <key>"
  r2_setup
  key_exists "$1"
}

case "${1:-}" in
  upload-dmg) shift; cmd_upload_dmg "$@" ;;
  sync-appcast) shift; cmd_sync_appcast "$@" ;;
  exists) shift; cmd_exists "$@" ;;
  -h | --help) usage ;;
  *) usage >&2; exit 1 ;;
esac
