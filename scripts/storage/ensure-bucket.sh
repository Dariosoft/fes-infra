#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
MINIO_FORWARD_PORT=${MINIO_FORWARD_PORT:-19001}
. "$(dirname "$0")/../lib/minio.sh"

POLICY_FILE=$(mktemp)
minio_forward
trap 'rm -f "$POLICY_FILE"; minio_stop' EXIT

while IFS= read -r key; do
  bucket=$(minio_bucket_for "$key")
  policy=$(minio_policy_for "$key")

  mc mb --ignore-existing "friendly/$bucket" >/dev/null

  minio_policy_json "$bucket" >"$POLICY_FILE"
  if mc admin policy info friendly "$policy" >/dev/null 2>&1; then
    mc admin policy remove friendly "$policy" >/dev/null 2>&1 || true
  fi
  if ! mc admin policy info friendly "$policy" >/dev/null 2>&1; then
    mc admin policy create friendly "$policy" "$POLICY_FILE" >/dev/null
  fi

  access_name=$(minio_access_key_name "$key")
  secret_name=$(minio_secret_key_name "$key")
  access_key=$(kubectl -n apps get secret app-secrets -o jsonpath="{.data.${access_name}}" 2>/dev/null | openssl base64 -d -A 2>/dev/null || true)
  secret_key=$(kubectl -n apps get secret app-secrets -o jsonpath="{.data.${secret_name}}" 2>/dev/null | openssl base64 -d -A 2>/dev/null || true)

  log_info "Bucket $bucket and policy $policy are ready in MinIO."

  if [ -z "$access_key" ] || [ -z "$secret_key" ]; then
    log_error "Dedicated credentials $access_name/$secret_name are missing from app-secrets."
    log_error "Not inventing credentials: set them and rerun. See docs/product-images.md and docs/shop-images.md."
    continue
  fi

  if ! mc admin user info friendly "$access_key" >/dev/null 2>&1; then
    mc admin user add friendly "$access_key" "$secret_key" >/dev/null
  fi
  mc admin policy attach friendly "$policy" --user "$access_key" >/dev/null 2>&1 || true

  log_info "User $access_key (policy $policy) is ready in MinIO."
done <<EOF
$(minio_buckets)
EOF
