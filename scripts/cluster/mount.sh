#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"

MOUNT_LOG=/tmp/friendly-e-shop-minikube-mount.log
MOUNT_TARGET=/friendly-e-shop
VERIFY_FILE="$MOUNT_TARGET/order-api/src/main/java/com/friendlyeshop/order/OrderApiApplication.java"
VERIFY_DIR="$MOUNT_TARGET/panel-web/src/app"

mount_is_healthy() {
  minikube --profile "$PROFILE" ssh -- stat "$VERIFY_FILE" >/dev/null 2>&1 || return 1
  minikube --profile "$PROFILE" ssh -- ls "$VERIFY_DIR" >/dev/null 2>&1 || return 1
  minikube --profile "$PROFILE" ssh -- find "$VERIFY_DIR" -maxdepth 1 >/dev/null 2>&1
}

stop_stale_mount() {
  local pids
  pids=$(pgrep -f "minikube --profile ${PROFILE} mount ${WORKSPACE}:${MOUNT_TARGET}" || true)
  if [ -n "$pids" ]; then
    log_info "Stopping stale source mount"
    while read -r pid; do
      [ -n "$pid" ] || continue
      kill "$pid" 2>/dev/null || true
    done <<< "$pids"
    sleep 1
    while read -r pid; do
      [ -n "$pid" ] || continue
      kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null || true
    done <<< "$pids"
  fi
  minikube --profile "$PROFILE" ssh -- sudo umount -l "$MOUNT_TARGET" >/dev/null 2>&1 || true
}

start_mount() {
  log_info "Mounting $WORKSPACE into the Minikube node at $MOUNT_TARGET"
  python3 - "$PROFILE" "$WORKSPACE" "$MOUNT_LOG" <<'PY'
import subprocess
import sys

profile, workspace, log_path = sys.argv[1:]
log = open(log_path, "ab", buffering=0)
subprocess.Popen(
    ["minikube", "--profile", profile, "mount", f"{workspace}:/friendly-e-shop"],
    stdout=log,
    stderr=subprocess.STDOUT,
    stdin=subprocess.DEVNULL,
    start_new_session=True,
)
PY
}

wait_for_mount() {
  log_info "Waiting for the source mount to become healthy"
  for _ in $(seq 1 90); do
    if mount_is_healthy; then
      return 0
    fi
    sleep 1
  done
  return 1
}

if [ "$(minikube --profile "$PROFILE" status --format '{{.Host}}')" != "Running" ]; then
  log_error "Minikube profile '$PROFILE' is not running. Run make start first."
  exit 1
fi

if mount_is_healthy; then
  exit 0
fi

log_warn "The 9p source mount is broken; restarting it"
stop_stale_mount
start_mount
if ! wait_for_mount; then
  log_error "The source mount did not become healthy. See $MOUNT_LOG"
  exit 1
fi
log_info "Source mount is healthy again"
