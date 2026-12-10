#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/minio.sh"

minio_forward

while IFS= read -r key; do
  bucket=$(minio_bucket_for "$key")
  dest=$(minio_dir_for "$key")

  mkdir -p "$dest"
  mc mirror --overwrite "friendly/$bucket" "$dest" >/dev/null
  log_info "$bucket mirrored to $dest"
done <<EOF
$(minio_buckets)
EOF
