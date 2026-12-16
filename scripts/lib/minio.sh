#!/usr/bin/env bash
# MinIO helpers. Source after common.sh.

MINIO_FORWARD_PORT=${MINIO_FORWARD_PORT:-19000}

# Declarative registry of buckets shared by provisioning and backup/restore.
# Each bucket declares its least-privilege policy, the app-secrets keys that
# hold its dedicated credentials and its local backup folder. Scripts iterate
# this list instead of duplicating bucket names.
MINIO_BUCKETS=(product-images shop-images)

minio_buckets() {
  printf '%s\n' "${MINIO_BUCKETS[@]}"
}

# Policy name scoped to a single bucket (least privilege).
minio_policy_for() {
  case "$1" in
    product-images) printf '%s\n' product-images-rw ;;
    shop-images) printf '%s\n' shop-images-rw ;;
    *) return 1 ;;
  esac
}

# Key names inside the app-secrets Secret holding the dedicated credentials.
minio_access_key_name() {
  case "$1" in
    product-images) printf '%s\n' product-images-access-key ;;
    shop-images) printf '%s\n' shop-images-access-key ;;
    *) return 1 ;;
  esac
}

minio_secret_key_name() {
  case "$1" in
    product-images) printf '%s\n' product-images-secret-key ;;
    shop-images) printf '%s\n' shop-images-secret-key ;;
    *) return 1 ;;
  esac
}

# Concrete bucket name, honoring the per-bucket environment override.
minio_bucket_for() {
  case "$1" in
    product-images) printf '%s\n' "${PRODUCT_IMAGES_BUCKET:-product-images}" ;;
    shop-images) printf '%s\n' "${SHOP_IMAGES_BUCKET:-shop-images}" ;;
    *) return 1 ;;
  esac
}

# Local backup folder, honoring the per-bucket environment override.
minio_dir_for() {
  case "$1" in
    product-images) printf '%s\n' "${PRODUCT_IMAGES_DIR:-$WORKSPACE/media/images}" ;;
    shop-images) printf '%s\n' "${SHOP_IMAGES_DIR:-$WORKSPACE/media/shop-images}" ;;
    *) return 1 ;;
  esac
}

# Least-privilege policy document scoped to a single bucket. Deterministic so
# repeating provisioning never changes the policy.
minio_policy_json() {
  cat <<JSON
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:GetBucketLocation", "s3:ListBucket"],
      "Resource": ["arn:aws:s3:::$1"]
    },
    {
      "Effect": "Allow",
      "Action": ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"],
      "Resource": ["arn:aws:s3:::$1/*"]
    }
  ]
}
JSON
}

minio_app_secret() {
  local key="$1"
  kubectl -n apps get secret app-secrets -o jsonpath="{.data.${key}}" 2>/dev/null \
    | openssl base64 -d -A 2>/dev/null || true
}

minio_ensure_buckets() {
  local policy_file key bucket policy access_name secret_name access_key secret_key
  policy_file=$(mktemp)

  while IFS= read -r key; do
    bucket=$(minio_bucket_for "$key")
    policy=$(minio_policy_for "$key")

    mc mb --ignore-existing "friendly/$bucket" >/dev/null

    minio_policy_json "$bucket" >"$policy_file"
    if mc admin policy info friendly "$policy" >/dev/null 2>&1; then
      mc admin policy remove friendly "$policy" >/dev/null 2>&1 || true
    fi
    if ! mc admin policy info friendly "$policy" >/dev/null 2>&1; then
      mc admin policy create friendly "$policy" "$policy_file" >/dev/null
    fi

    access_name=$(minio_access_key_name "$key")
    secret_name=$(minio_secret_key_name "$key")
    access_key=$(minio_app_secret "$access_name")
    secret_key=$(minio_app_secret "$secret_name")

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

  rm -f "$policy_file"
}

minio_forward() {
  local port=${1:-$MINIO_FORWARD_PORT}
  local user password
  user=$(kubectl -n platform get secret platform-secrets -o jsonpath='{.data.minio-root-user}' | openssl base64 -d -A)
  password=$(kubectl -n platform get secret platform-secrets -o jsonpath='{.data.minio-root-password}' | openssl base64 -d -A)
  kubectl -n platform port-forward service/minio "${port}:9000" >/tmp/friendly-e-shop-minio-forward.log 2>&1 &
  MINIO_FORWARD_PID=$!
  trap minio_stop EXIT
  sleep 3
  mc alias set friendly "http://127.0.0.1:${port}" "$user" "$password" >/dev/null
}

minio_stop() {
  [ -z "${MINIO_FORWARD_PID:-}" ] || kill "$MINIO_FORWARD_PID" 2>/dev/null || true
}
