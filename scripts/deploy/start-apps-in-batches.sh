#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/kube.sh"

APP_SERVICES=(panel-web client-web panel-api account-api catalog-api order-api payment-api analytics-api notifications-api)
APP_START_BATCHES_FILE=${APP_START_BATCHES_FILE:-$INFRA_ROOT/scripts/deploy/app-start-batches.conf}
MODE=${1:-}

if [ ! -f "$APP_START_BATCHES_FILE" ]; then
  log_error "Application startup batch file not found: $APP_START_BATCHES_FILE"
  exit 1
fi

APP_BATCHES=()
seen_services=" "
while IFS= read -r batch_line; do
  batch_line="${batch_line%%#*}"
  if [[ -z "${batch_line//[[:space:]]/}" ]]; then
    continue
  fi
  APP_BATCHES+=("$batch_line")
  read -r -a batch_services <<< "$batch_line"
  for service in "${batch_services[@]}"; do
    if [[ " ${APP_SERVICES[*]} " != *" ${service} "* ]]; then
      log_error "Unknown service in $APP_START_BATCHES_FILE: $service"
      exit 1
    fi
    seen_services="$seen_services$service "
  done
done < "$APP_START_BATCHES_FILE"

for service in "${APP_SERVICES[@]}"; do
  if [[ "$seen_services" != *" ${service} "* ]]; then
    log_error "Service ${service} is missing from $APP_START_BATCHES_FILE"
    exit 1
  fi
done

if [ "$MODE" = "--validate-only" ]; then
  log_info "Application startup batches are valid."
  exit 0
fi

if [ -z "$(k -n apps get deployment -o name 2>/dev/null)" ]; then
  log_error "No application deployments in namespace apps. Run make deploy first."
  exit 1
fi

apps_enforce=$(k get ns apps -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null || true)
if [ "$apps_enforce" != "privileged" ]; then
  log_error "The apps namespace is not privileged (current: ${apps_enforce:-missing})."
  log_error "Live-reload mounts hostPath volumes; run make deploy to apply the Minikube overlay."
  exit 1
fi

log_info "Waiting for platform dependencies"
wait_rollout platform statefulset/postgresql 300s
wait_rollout platform statefulset/rabbitmq 300s
wait_rollout platform statefulset/kafka 300s

log_info "Waiting for observability"
wait_rollout observability deployment/otel-collector 300s
wait_rollout observability deployment/prometheus 300s
wait_rollout observability deployment/loki 300s
wait_rollout observability deployment/tempo 300s
wait_rollout observability deployment/grafana 300s

log_info "Stopping application pods before the sequential startup"
k -n apps scale deployment --all --replicas=0
k -n apps wait --for=delete pod --all --timeout=180s 2>/dev/null || true

log_info "Starting applications in batches from $APP_START_BATCHES_FILE"
for batch_line in "${APP_BATCHES[@]}"; do
  read -r -a batch_services <<< "$batch_line"
  log_info "Batch: ${batch_services[*]}"
  for service in "${batch_services[@]}"; do
    k -n apps scale deployment "$service" --replicas=1
  done
  for service in "${batch_services[@]}"; do
    wait_rollout apps "deployment/${service}" 900s
  done
done

log_info "All application batches are ready."
