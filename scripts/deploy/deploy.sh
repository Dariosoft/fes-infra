#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"
. "$(dirname "$0")/../lib/kube.sh"

MOUNT_LOG=/tmp/friendly-e-shop-minikube-mount.log
services=(panel-web client-web panel-api account-api catalog-api order-api payment-api analytics-api notifications-api)

"$INFRA_ROOT/scripts/deploy/start-apps-in-batches.sh" --validate-only

if [ "$(minikube --profile "$PROFILE" status --format '{{.Host}}')" != "Running" ]; then
  log_error "Minikube profile '$PROFILE' is not running. Run make minikube-create first."
  exit 1
fi

"$INFRA_ROOT/scripts/cluster/mount.sh"

# containerd selects a Dockerfile stage with buildctl --opt target=dev.
# Java images are built from a temporary context that injects the Maven mirror;
# image build failures are verified below because minikube can return 0 on failure.
MAVEN_SETTINGS="$INFRA_ROOT/scripts/build/maven-settings.xml"

is_java_service() {
  case "$1" in
    account-api|catalog-api|order-api|payment-api|analytics-api|notifications-api) return 0 ;;
    *) return 1 ;;
  esac
}

image_present_in_node() {
  local service="$1"
  minikube --profile "$PROFILE" ssh -- sudo crictl images 2>/dev/null \
    | awk -v expected="docker.io/friendly-e-shop/${service}:live" \
      '$1 ":" $2 == expected { found = 1 } END { exit found ? 0 : 1 }'
}

build_live_image() {
  local service="$1"
  if ! is_java_service "$service"; then
    minikube --profile "$PROFILE" image build \
      --build-opt opt=target=dev \
      -t "friendly-e-shop/${service}:live" \
      "$WORKSPACE/$service"
    return
  fi

  local context
  context=$(mktemp -d "${TMPDIR:-/tmp}/fes-live-${service}.XXXXXX")
  cp "$WORKSPACE/$service/pom.xml" "$WORKSPACE/$service/checkstyle.xml" "$context/"
  cp -R "$WORKSPACE/$service/src" "$context/src"
  cp "$MAVEN_SETTINGS" "$context/settings.xml"
  cp "$WORKSPACE/$service/Dockerfile" "$context/Dockerfile"
  python3 "$INFRA_ROOT/scripts/build/patch-java-dockerfile.py" "$context/Dockerfile"
  minikube --profile "$PROFILE" image build \
    --build-opt opt=target=dev \
    -t "friendly-e-shop/${service}:live" \
    "$context"
  rm -rf "$context"
}

for service in "${services[@]}"; do
  if [ "${FORCE_LIVE_BUILD:-}" != 1 ] && image_present_in_node "$service"; then
    continue
  fi
  log_info "Building live image friendly-e-shop/${service}:live"
  build_live_image "$service"
done

for service in "${services[@]}"; do
  if ! image_present_in_node "$service"; then
    log_error "Image friendly-e-shop/${service}:live is missing after the build."
    log_error "minikube image build can return 0 on failure; check Maven/network and rerun with FORCE_LIVE_BUILD=1."
    exit 1
  fi
done

# The patched MinIO release is not an app image and only changes when its pinned tag does,
# so it is built on demand instead of on every deploy.
minio_image=friendly-e-shop/minio:RELEASE.2025-10-15T17-29-55Z
minio_built=0
if ! minikube --profile "$PROFILE" image ls | grep -F "$minio_image" >/dev/null; then
  log_info "Building $minio_image"
  minikube --profile "$PROFILE" image build -t "$minio_image" "$INFRA_ROOT/images/minio"
  minio_built=1
fi

if ! minikube --profile "$PROFILE" ssh -- sudo crictl images 2>/dev/null \
  | awk -v expected="docker.io/${minio_image}" \
    '$1 ":" $2 == expected { found = 1 } END { exit found ? 0 : 1 }'; then
  log_error "Image ${minio_image} is missing after the build."
  exit 1
fi

"$INFRA_ROOT/scripts/cluster/tls.sh"
# Phase 1: namespaces, secrets and platform dependencies. No application is
# created yet, so nothing can start before RabbitMQ and its topology exist.
k apply -f "$INFRA_ROOT/kubernetes/base/namespaces.yaml"
k apply -f "$INFRA_ROOT/kubernetes/overlays/minikube/resources/secrets.yaml"
k apply -f "$INFRA_ROOT/kubernetes/base/platform/postgresql.yaml" \
  -f "$INFRA_ROOT/kubernetes/base/platform/rabbitmq.yaml" \
  -f "$INFRA_ROOT/kubernetes/base/platform/kafka.yaml" \
  -f "$INFRA_ROOT/kubernetes/base/platform/minio.yaml" \
  -f "$INFRA_ROOT/kubernetes/base/platform/network-policies.yaml"
wait_rollout platform statefulset/postgresql 300s
wait_rollout platform statefulset/rabbitmq 300s
wait_rollout platform statefulset/kafka 300s

# Recreate the topology Job on every deploy. It is idempotent and repairs a
# broker whose volume was lost. The Completed Job remains available for the
# order-api and catalog-api initContainers.
k -n platform delete job/rabbitmq-topology --ignore-not-found
k apply -f "$INFRA_ROOT/kubernetes/base/platform/rabbitmq-topology.yaml"
log_info "Waiting for the RabbitMQ topology declaration"
k -n platform wait --for=condition=complete --timeout=300s job/rabbitmq-topology

# Declare the Kafka topic after the broker is ready and before the apps start.
k -n platform delete job/kafka-topology --ignore-not-found
k apply -f "$INFRA_ROOT/kubernetes/base/platform/kafka-topology.yaml"
log_info "Waiting for the Kafka topology declaration"
k -n platform wait --for=condition=complete --timeout=300s job/kafka-topology

# Phase 2: applications, ingress, observability and the rest of the overlay.
kustomize build --load-restrictor LoadRestrictionsNone "$INFRA_ROOT/kubernetes/overlays/minikube" \
  | kubectl --context "$PROFILE" apply -f -
"$INFRA_ROOT/scripts/secrets/load-google-oauth.sh"

# Applications are started in controlled batches so the single Minikube node
# does not compile several Java services and run several dev servers at once.
# The order lives in app-start-batches.conf and can be overridden with
# APP_START_BATCHES_FILE.
log_info "Stopping application pods before the sequential startup"
kubectl --context "$PROFILE" -n apps scale deployment --all --replicas=0
kubectl --context "$PROFILE" -n apps wait --for=delete pod --all --timeout=180s 2>/dev/null || true

if [ "$minio_built" = 1 ]; then
  kubectl --context "$PROFILE" -n platform rollout restart statefulset/minio
fi

wait_rollout platform statefulset/minio 300s
"$INFRA_ROOT/scripts/storage/ensure-bucket.sh"
if [ -d "$WORKSPACE/media/images" ] || [ -d "$WORKSPACE/media/shop-images" ]; then
  RESTORE_OVERWRITE=0 "$INFRA_ROOT/scripts/storage/restore-images.sh" || log_warn "Image restore skipped."
fi
wait_rollout observability deployment/otel-collector 300s
wait_rollout observability deployment/prometheus 300s
wait_rollout observability deployment/loki 300s
wait_rollout observability deployment/tempo 300s
wait_rollout observability deployment/grafana 300s

"$INFRA_ROOT/scripts/deploy/start-apps-in-batches.sh"

log_info "Minikube is serving the mounted checkouts."
log_info "Edit local files; the running services reload without another deploy."
log_info "After a dependency change, rerun make deploy with FORCE_LIVE_BUILD=1."
log_info "The source mount stays up on its own. Its log is $MOUNT_LOG"
