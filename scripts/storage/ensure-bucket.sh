#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
MINIO_FORWARD_PORT=${MINIO_FORWARD_PORT:-19001}
. "$(dirname "$0")/../lib/minio.sh"

minio_forward
trap minio_stop EXIT

minio_ensure_buckets
