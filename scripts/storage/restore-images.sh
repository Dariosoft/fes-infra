#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/minio.sh"

mirror_flags=()
if [ "${RESTORE_OVERWRITE:-1}" = "1" ]; then
  mirror_flags=(--overwrite)
fi

minio_forward

while IFS= read -r key; do
  bucket=$(minio_bucket_for "$key")
  src=$(minio_dir_for "$key")

  if [ ! -d "$src" ]; then
    log_warn "Skipping $bucket: source directory $src does not exist"
    continue
  fi

  mc mb --ignore-existing "friendly/$bucket" >/dev/null
  if [ "${#mirror_flags[@]}" -gt 0 ]; then
    mc mirror "${mirror_flags[@]}" "$src" "friendly/$bucket" >/dev/null
  else
    mc mirror "$src" "friendly/$bucket" >/dev/null
  fi
  log_info "$bucket restored from $src"
done <<EOF
$(minio_buckets)
EOF
