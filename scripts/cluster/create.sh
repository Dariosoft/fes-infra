#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"

CPUS=${MINIKUBE_CPUS:-8}
MEMORY=${MINIKUBE_MEMORY:-12288}

docker info >/dev/null
minikube start --profile "$PROFILE" --driver docker --cpus "$CPUS" --memory "$MEMORY"
minikube --profile "$PROFILE" addons enable ingress
minikube --profile "$PROFILE" addons enable metrics-server
kubectl config use-context "$PROFILE" >/dev/null

# The metrics-server addon ships 1s probes and no CPU headroom; on a loaded
# single node it restarts and leaves kubectl top without metrics. Keep it
# responsive after every create/start.
METRICS_SERVER_PATCH='{"spec":{"template":{"spec":{"containers":[{"name":"metrics-server","resources":{"requests":{"cpu":"200m","memory":"256Mi"},"limits":{"cpu":"1","memory":"512Mi"}},"livenessProbe":{"timeoutSeconds":5,"failureThreshold":6},"readinessProbe":{"timeoutSeconds":5,"failureThreshold":6},"startupProbe":{"httpGet":{"path":"/livez","port":"https","scheme":"HTTPS"},"failureThreshold":30,"periodSeconds":5}}]}}}}'
kubectl --context "$PROFILE" -n kube-system patch deployment metrics-server --type=strategic -p "$METRICS_SERVER_PATCH"
kubectl --context "$PROFILE" -n kube-system rollout status deployment/metrics-server --timeout=300s

kubectl --context "$PROFILE" apply -f "$INFRA_ROOT/kubernetes/base/namespaces.yaml"
kubectl --context "$PROFILE" label namespace apps pod-security.kubernetes.io/enforce=privileged --overwrite >/dev/null
log_info "Cluster namespaces are ready."

ip=$(minikube --profile "$PROFILE" ip)
log_info "Minikube node IP: $ip"
log_info "On macOS with the Docker driver, run 'minikube tunnel -p $PROFILE' and map the local names to 127.0.0.1."
log_info "127.0.0.1 market.friendly-e-shop.duckdns.org panel.friendly-e-shop.duckdns.org api.friendly-e-shop.duckdns.org grafana.friendly-e-shop.test mailpit.friendly-e-shop.test"
