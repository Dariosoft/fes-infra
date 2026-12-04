# Hostinger Preparation

The Hostinger overlay and Terraform code are templates and are not applied automatically. Published GHCR tags belong to that overlay. Minikube does not pull them: `make deploy` mounts the local application checkouts and reloads frontends and backends from those files.

Before deployment:

1. Contract or select a VPS in Brazil and measure latency from Argentina.
2. The overlay is configured for `dariosoft`, `friendly-e-shop.cloud` and
   `dariofg93soft@gmail.com`. If the environment changes, update the GitHub owner in
   `kustomization.yaml`, the base domain in the ingress and env patches (including `catalog-api`'s
   `BROWSER_ORIGINS`), and the email in `cert-manager.yaml`.
3. Publish the application images to GHCR. Each service repository publishes
   `ghcr.io/dariosoft/<service>:0.1.0` for `linux/amd64` on push to `main`, on a
   `v*` tag, or manually (see `.github/workflows/publish-image.yml`); `fes-infra`
   publishes the MinIO image. The overlay attaches `ghcr-pull-secret`, so create
   a GitHub token with `read:packages` and fill the two `ghcr-pull-secret`
   entries described in `docs/secrets.md` even while the packages are public.
4. Install K3s and cert-manager.
5. Create encrypted SOPS secrets and apply them before the overlay (see `docs/secrets.md`).
6. Point DNS records (`market`, `panel`, `api`, `grafana`) at the VPS IPv4 address.
7. Render and inspect `kustomize build kubernetes/overlays/hostinger`.
8. Apply the overlay and verify every rollout. The `order-api` and `catalog-api` pods include
   `initContainers` that wait for `job/rabbitmq-topology` to exist and complete, so they do not
   start their main container before the queues exist.
9. Wait for the `rabbitmq-topology` Job in `platform` to reach `Completed` before closing the
   deployment; it declares the same RabbitMQ exchanges, queues, TTLs and bindings as Minikube
   (`kubectl -n platform wait --for=condition=complete --timeout=300s job/rabbitmq-topology`). The
   Job is kept after completion so the application `initContainers` can observe it on later pod
   restarts. If the broker volume is lost while the `Job` is `Completed`, delete the `Job` and
   reapply the overlay.
10. Wait for the `kafka-topology` Job in `platform` to reach `Completed` before closing the
    deployment; it declares the `orders.events` topic consumed by `analytics-api` and
    `notifications-api` (`kubectl -n platform wait --for=condition=complete --timeout=300s
    job/kafka-topology`). The Job is kept after completion for the application `initContainers`.
    If the Kafka volume is lost, delete the Job and reapply the overlay.
11. The overlay runs Prometheus, Loki, Tempo and Grafana in the `observability` namespace.
    Grafana is exposed at `https://grafana.friendly-e-shop.cloud` (TLS via cert-manager; add its
    A record) and is also reachable with `make observability` (port-forward). Admin password in
    `observability-secrets/grafana-admin-password`.

PostgreSQL on Hostinger uses the Debian image (`postgres:18.4`) with `io_method=sync` and
TCP probes (`postgresql-startup-patch.yaml`). The Alpine variant's `postgres` UID (70) conflicts
with the manifest's `runAsUser: 999`, and its async I/O can hang the init. Keep this patch when the
base image changes.

Terraform is disabled by default because applying an enabled Hostinger VPS resource can purchase a subscription, while destroying it can cancel that subscription. Review the provider behavior and plan output before changing `enable_vps_provisioning`.
