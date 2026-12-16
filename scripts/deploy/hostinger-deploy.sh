#!/usr/bin/env bash
# Sequential, no-downtime deploy for the Hostinger single-node K3s cluster.
#
# The overlay is applied with every application Deployment paused, so the new
# pod template is registered without starting a second JVM or frontend. Then
# the applications are resumed in batches from hostinger-batches.conf and each
# rollout is awaited. Applications are never scaled to zero: the previous pods
# keep serving while the new template is applied.
#
# Usage:
#   ./scripts/deploy/hostinger-deploy.sh [--validate-only]
#
# Local (a kubeconfig that points at Hostinger):
#   KUBECONFIG=/path/to/k3s.yaml SECRETS_FILE=... ./scripts/deploy/hostinger-deploy.sh
#
# From CI over SSH (no kubeconfig on the runner):
#   DEPLOY_SSH_HOST=... DEPLOY_SSH_USER=deploy ./scripts/deploy/hostinger-deploy.sh
#
# Optional environment:
#   DEPLOY_SSH_PORT          SSH port (default 22).
#   DEPLOY_SSH_KEY           private key used by ssh.
#   DEPLOY_KUBECTL           kubectl binary on the node (default kubectl).
#   DEPLOY_REMOTE_KUBECONFIG kubeconfig on the node (default /home/deploy/.kube/config).
#   HOSTINGER_BATCHES_FILE   batch file (default scripts/deploy/hostinger-batches.conf).
#   KUBE_CONTEXT             kubectl context for the local mode.
#   MINIO_FORWARD_PORT       local port for the temporary MinIO port-forward (default 19001).
#   HOSTINGER_MINIO_REMOTE_PORT remote node port used over SSH (default 19001).
#   SECRETS_FILE             SOPS-encrypted secrets to apply before the overlay.
#   SOPS_AGE_KEY_FILE        age key used by sops (CI writes it from a secret).
#   ROLLOUT_TIMEOUT          per-application timeout (default 900s).
#   PLATFORM_TIMEOUT         platform and observability timeout (default 600s).
#   TOPOLOGY_TIMEOUT         topology job timeout (default 300s).
#   SMOKE_TEST=1             run the public smoke test after the last batch.
#   SMOKE_STOREFRONT_URL     storefront URL used by the smoke test.
#   SMOKE_PANEL_URL          seller panel URL used by the smoke test.
#   SMOKE_CATALOG_URL        public catalog URL used by the smoke test.

. "$(dirname "$0")/../lib/common.sh"
MINIO_FORWARD_PORT=${MINIO_FORWARD_PORT:-19001}
. "$(dirname "$0")/../lib/minio.sh"

DEPLOY_SSH_HOST=${DEPLOY_SSH_HOST:-}
DEPLOY_SSH_USER=${DEPLOY_SSH_USER:-}
DEPLOY_SSH_PORT=${DEPLOY_SSH_PORT:-22}
DEPLOY_SSH_KEY=${DEPLOY_SSH_KEY:-}
DEPLOY_KUBECTL=${DEPLOY_KUBECTL:-kubectl}
DEPLOY_REMOTE_KUBECONFIG=${DEPLOY_REMOTE_KUBECONFIG:-/home/deploy/.kube/config}
KUBE_CONTEXT=${KUBE_CONTEXT:-}
HOSTINGER_BATCHES_FILE=${HOSTINGER_BATCHES_FILE:-$INFRA_ROOT/scripts/deploy/hostinger-batches.conf}
SECRETS_FILE=${SECRETS_FILE:-}
ROLLOUT_TIMEOUT=${ROLLOUT_TIMEOUT:-900s}
PLATFORM_TIMEOUT=${PLATFORM_TIMEOUT:-600s}
TOPOLOGY_TIMEOUT=${TOPOLOGY_TIMEOUT:-300s}
SMOKE_TEST=${SMOKE_TEST:-0}
SMOKE_STOREFRONT_URL=${SMOKE_STOREFRONT_URL:-https://market.friendly-e-shop.cloud/}
SMOKE_PANEL_URL=${SMOKE_PANEL_URL:-https://panel.friendly-e-shop.cloud/}
SMOKE_CATALOG_URL=${SMOKE_CATALOG_URL:-https://api.friendly-e-shop.cloud/catalog/publication}
MODE=${1:-}

APP_SERVICES=(panel-web client-web panel-api account-api catalog-api order-api payment-api analytics-api notifications-api)
APP_BATCHES=()
CHANGED_SERVICES=()
OVERLAY_APPLIED=0
TMP_OVERLAY="$INFRA_ROOT/kubernetes/overlays/.hostinger-deploy-$$"
DEPLOY_SSH_TARGET=""
DEPLOY_SSH_ARGS=()
MINIO_FORWARD_PIDS=()

configure_ssh() {
  if [[ -n "$DEPLOY_SSH_HOST" ]]; then
    DEPLOY_SSH_TARGET="$DEPLOY_SSH_HOST"
    if [[ -n "$DEPLOY_SSH_USER" ]]; then
      DEPLOY_SSH_TARGET="$DEPLOY_SSH_USER@$DEPLOY_SSH_HOST"
    fi
    DEPLOY_SSH_ARGS=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -p "$DEPLOY_SSH_PORT")
    if [[ -n "$DEPLOY_SSH_KEY" ]]; then
      DEPLOY_SSH_ARGS+=(-i "$DEPLOY_SSH_KEY")
    fi
  fi
}

# Runs kubectl locally or on the Hostinger node through SSH. With SSH the
# kubeconfig lives on the node and the runner only needs the private key.
_kubectl() {
  if [[ -n "$DEPLOY_SSH_HOST" ]]; then
    # The K3s kubectl symlink defaults to /etc/rancher/k3s/k3s.yaml, which only
    # root can read. Point it at the deploy user's own copy.
    ssh "${DEPLOY_SSH_ARGS[@]}" "$DEPLOY_SSH_TARGET" env "KUBECONFIG=$DEPLOY_REMOTE_KUBECONFIG" "$DEPLOY_KUBECTL" "$@"
    return
  fi

  if [[ -n "$KUBE_CONTEXT" ]]; then
    kubectl --context "$KUBE_CONTEXT" "$@"
  else
    kubectl "$@"
  fi
}

minio_app_secret() {
  local key="$1"
  _kubectl -n apps get secret app-secrets -o jsonpath="{.data.${key}}" 2>/dev/null \
    | openssl base64 -d -A 2>/dev/null || true
}

minio_stop() {
  local pid
  if [[ ${#MINIO_FORWARD_PIDS[@]} -gt 0 ]]; then
    for pid in "${MINIO_FORWARD_PIDS[@]}"; do
      kill "$pid" 2>/dev/null || true
    done
  fi
  MINIO_FORWARD_PIDS=()
}

minio_forward() {
  local port=${1:-$MINIO_FORWARD_PORT}
  local remote_port=${HOSTINGER_MINIO_REMOTE_PORT:-19001}
  local user password forward_log
  forward_log="${TMPDIR:-/tmp}/friendly-e-shop-hostinger-minio-forward.log"

  user=$(_kubectl -n platform get secret platform-secrets -o jsonpath='{.data.minio-root-user}' | openssl base64 -d -A)
  password=$(_kubectl -n platform get secret platform-secrets -o jsonpath='{.data.minio-root-password}' | openssl base64 -d -A)

  if [[ -n "$DEPLOY_SSH_HOST" ]]; then
    ssh "${DEPLOY_SSH_ARGS[@]}" "$DEPLOY_SSH_TARGET" \
      env "KUBECONFIG=$DEPLOY_REMOTE_KUBECONFIG" "$DEPLOY_KUBECTL" \
      -n platform port-forward --address 127.0.0.1 service/minio "${remote_port}:9000" \
      >"$forward_log" 2>&1 &
    MINIO_FORWARD_PIDS+=("$!")
    ssh "${DEPLOY_SSH_ARGS[@]}" -o ExitOnForwardFailure=yes -N \
      -L "127.0.0.1:${port}:127.0.0.1:${remote_port}" \
      "$DEPLOY_SSH_TARGET" >"$forward_log.ssh" 2>&1 &
    MINIO_FORWARD_PIDS+=("$!")
  else
    _kubectl -n platform port-forward --address 127.0.0.1 service/minio "${port}:9000" \
      >"$forward_log" 2>&1 &
    MINIO_FORWARD_PIDS+=("$!")
  fi

  for _ in $(seq 1 30); do
    if mc alias set friendly "http://127.0.0.1:${port}" "$user" "$password" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  log_error "MinIO port-forward did not become ready; see $forward_log"
  return 1
}

parse_batches() {
  if [[ ! -f "$HOSTINGER_BATCHES_FILE" ]]; then
    log_error "Application rollout batch file not found: $HOSTINGER_BATCHES_FILE"
    exit 1
  fi

  local line service seen_services=" "
  while IFS= read -r line; do
    line="${line%%#*}"
    if [[ -z "${line//[[:space:]]/}" ]]; then
      continue
    fi
    APP_BATCHES+=("$line")
    read -r -a services <<< "$line"
    for service in "${services[@]}"; do
      if [[ " ${APP_SERVICES[*]} " != *" ${service} "* ]]; then
        log_error "Unknown service in $HOSTINGER_BATCHES_FILE: $service"
        exit 1
      fi
      seen_services="$seen_services$service "
    done
  done < "$HOSTINGER_BATCHES_FILE"

  for service in "${APP_SERVICES[@]}"; do
    if [[ "$seen_services" != *" ${service} "* ]]; then
      log_error "Service ${service} is missing from $HOSTINGER_BATCHES_FILE"
      exit 1
    fi
  done
}

render_paused_overlay() {
  mkdir -p "$TMP_OVERLAY"
  cat > "$TMP_OVERLAY/kustomization.yaml" <<'EOF'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ../hostinger
patches:
  - target: {kind: Deployment, namespace: apps}
    patch: |-
      - op: add
        path: /spec/paused
        value: true
EOF
  kustomize build --load-restrictor LoadRestrictionsNone "$TMP_OVERLAY"
}

resume_all_applications() {
  local service
  for service in "${APP_SERVICES[@]}"; do
    _kubectl -n apps rollout resume "deployment/$service" >/dev/null 2>&1 || true
  done
}

rollback_services() {
  local service
  for service in "${CHANGED_SERVICES[@]}"; do
    log_warn "Rolling back apps/deployment/${service}"
    _kubectl -n apps rollout undo "deployment/$service" || true
  done
  for service in "${CHANGED_SERVICES[@]}"; do
    _kubectl -n apps rollout status "deployment/$service" --timeout="$ROLLOUT_TIMEOUT" || true
  done
}

on_exit() {
  local code=$?
  if [[ "$code" -ne 0 && "$OVERLAY_APPLIED" -eq 1 ]]; then
    # Never leave the applications paused: a paused Deployment keeps the old
    # pods but silently ignores every later template change.
    resume_all_applications
  fi
  minio_stop
  rm -rf "$TMP_OVERLAY"
}
trap on_exit EXIT

# Create the temporary directory before any redirection uses it. The script
# writes the before/after pod templates and the rendered manifest there.
mkdir -p "$TMP_OVERLAY"

smoke_test() {
  if [[ "$SMOKE_TEST" != 1 ]]; then
    return 0
  fi
  require_cmd curl
  log_info "Running smoke test against the public routes"
  local url
  for url in "$SMOKE_STOREFRONT_URL" "$SMOKE_PANEL_URL" "$SMOKE_CATALOG_URL"; do
    if ! curl --fail --silent --show-error --retry 5 --retry-delay 5 --max-time 20 "$url" >/dev/null; then
      log_error "Smoke test failed for $url"
      return 1
    fi
    log_info "Smoke test OK: $url"
  done
}

parse_batches
require_cmd kustomize
if [[ -n "$DEPLOY_SSH_HOST" ]]; then
  require_cmd ssh
else
  require_cmd kubectl
fi

if [[ "$MODE" == "--validate-only" ]]; then
  render_paused_overlay >/dev/null
  log_info "Hostinger deploy render and application batches are valid."
  exit 0
fi
if [[ -n "$MODE" ]]; then
  log_error "Unknown argument: $MODE"
  exit 1
fi

configure_ssh
require_cmd mc
require_cmd openssl

log_info "Applying namespaces"
# Pipe the local file: when kubectl runs on the node over SSH, a local path on
# the runner does not exist there.
_kubectl apply -f - < "$INFRA_ROOT/kubernetes/base/namespaces.yaml"

if [[ -n "$SECRETS_FILE" ]]; then
  require_cmd sops
  log_info "Applying SOPS secrets from $SECRETS_FILE"
  sops -d "$SECRETS_FILE" | _kubectl apply -f -
fi

log_info "Recording the current application pod templates"
for service in "${APP_SERVICES[@]}"; do
  _kubectl -n apps get deployment "$service" -o jsonpath='{.spec.template}' \
    > "$TMP_OVERLAY/before-$service.json" 2>/dev/null || true
done

log_info "Applying the Hostinger overlay with application Deployments paused"
render_paused_overlay > "$TMP_OVERLAY/rendered.yaml"
OVERLAY_APPLIED=1
_kubectl apply -f - < "$TMP_OVERLAY/rendered.yaml"

for service in "${APP_SERVICES[@]}"; do
  _kubectl -n apps get deployment "$service" -o jsonpath='{.spec.template}' \
    > "$TMP_OVERLAY/after-$service.json" 2>/dev/null || true
  if ! cmp -s "$TMP_OVERLAY/before-$service.json" "$TMP_OVERLAY/after-$service.json"; then
    CHANGED_SERVICES+=("$service")
  fi
done

if [[ ${#CHANGED_SERVICES[@]} -gt 0 ]]; then
  log_info "Applications with a new pod template: ${CHANGED_SERVICES[*]}"
else
  log_info "No application pod template changed; validating the current rollouts"
fi

log_info "Waiting for platform data stores"
for name in postgresql rabbitmq kafka minio; do
  _kubectl -n platform rollout status "statefulset/$name" --timeout="$PLATFORM_TIMEOUT"
done

log_info "Ensuring MinIO buckets, policies and users"
if ! minio_forward; then
  log_error "Could not reach MinIO through the temporary port-forward"
  exit 1
fi
minio_ensure_buckets
minio_stop

log_info "Waiting for topology jobs"
for job in rabbitmq-topology kafka-topology; do
  if ! _kubectl -n platform wait --for=condition=complete --timeout="$TOPOLOGY_TIMEOUT" "job/$job"; then
    log_error "Topology job $job did not complete. If the broker volume was lost, delete the job and reapply."
    exit 1
  fi
done

log_info "Waiting for observability"
for name in otel-collector prometheus loki tempo grafana; do
  _kubectl -n observability rollout status "deployment/$name" --timeout="$PLATFORM_TIMEOUT"
done

log_info "Resuming applications in batches from $HOSTINGER_BATCHES_FILE"
for batch_line in "${APP_BATCHES[@]}"; do
  read -r -a batch_services <<< "$batch_line"
  log_info "Batch: ${batch_services[*]}"

  # Resume the whole batch first and wait afterwards: the deployments inside a
  # batch were sized to overlap safely, and waiting between them would idle the
  # node instead of using the burst.
  for service in "${batch_services[@]}"; do
    _kubectl -n apps rollout resume "deployment/$service" >/dev/null
  done

  for service in "${batch_services[@]}"; do
    if ! _kubectl -n apps rollout status "deployment/$service" --timeout="$ROLLOUT_TIMEOUT"; then
      log_error "Rollout failed for apps/deployment/$service"
      rollback_services
      exit 1
    fi
  done
done

if ! smoke_test; then
  log_error "Smoke test failed after the deployment"
  rollback_services
  exit 1
fi

log_info "All application batches are ready."
