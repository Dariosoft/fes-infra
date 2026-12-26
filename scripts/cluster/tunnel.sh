#!/usr/bin/env bash
. "$(dirname "$0")/../lib/common.sh"

postgres_pid=
minio_pid=
ingress_pid=
local_hosts=(
  market.friendly-e-shop.duckdns.org
  panel.friendly-e-shop.duckdns.org
  api.friendly-e-shop.duckdns.org
  grafana.friendly-e-shop.test
  mailpit.friendly-e-shop.test
)

cleanup() {
  [ -z "$postgres_pid" ] || kill "$postgres_pid" 2>/dev/null || true
  [ -z "$minio_pid" ] || kill "$minio_pid" 2>/dev/null || true
  [ -z "$ingress_pid" ] || sudo -n kill "$ingress_pid" 2>/dev/null || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ensure_local_hosts() {
  local host missing=()
  for host in "${local_hosts[@]}"; do
    if ! awk -v host="$host" '$1 == "127.0.0.1" { for (i = 2; i <= NF; i++) if ($i == host) found = 1 } END { exit !found }' /etc/hosts; then
      missing+=("$host")
    fi
  done
  if [ ${#missing[@]} -gt 0 ]; then
    printf '127.0.0.1 %s\n' "${missing[*]}" | sudo tee -a /etc/hosts >/dev/null
    log_info "Mapped local hosts to 127.0.0.1: ${missing[*]}"
  fi
}

sudo -v
ensure_local_hosts
kubectl -n platform port-forward service/postgresql 5432:5432 &
postgres_pid=$!
kubectl -n platform port-forward service/minio 9000:9000 &
minio_pid=$!
sudo -n kubectl -n ingress-nginx port-forward service/ingress-nginx-controller 80:80 443:443 &
ingress_pid=$!
wait "$ingress_pid"
