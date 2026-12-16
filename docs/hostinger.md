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

## Deployment walkthrough

This sequence reproduces a real rollout from the provisioned VM to the public application
endpoints. Run it from `infra/` with SSH access to the VPS. The overlay currently targets
`friendly-e-shop.cloud`; replace `<vps-ip>`, `<vps-id>` and `<kubeconfig>` if the environment
changes.

First, check the rendered manifests without touching the cluster:

```bash
make validate
make policy
make consistency
```

### 1. Provision or adopt the VPS

```bash
export HOSTINGER_API_TOKEN=...
cp terraform/hostinger/terraform.tfvars.example terraform/hostinger/terraform.tfvars
# Set enable_vps_provisioning = true, plan, data_center_id, template_id, hostname and ssh_public_key.
terraform -chdir=terraform/hostinger init
terraform -chdir=terraform/hostinger plan -out=tfplan
terraform -chdir=terraform/hostinger apply tfplan
```

If the VPS already exists, adopt it instead of buying another one:

```bash
terraform -chdir=terraform/hostinger import 'hostinger_vps.friendly_e_shop[0]' <vps-id>
```

### 2. Bootstrap K3s

```bash
ssh root@<vps-ip> 'bash -s' < terraform/hostinger/scripts/bootstrap-k3s.sh
ssh root@<vps-ip> 'kubectl get nodes'
```

The script installs K3s v1.35.2+k3s1 with secrets encryption and waits for the node to be Ready.

### 3. Bring the kubeconfig locally

```bash
mkdir -p ~/projects/friendly-e-shop/prod/k3s
scp root@<vps-ip>:/etc/rancher/k3s/k3s.yaml ~/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml
chmod 600 ~/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml
```

The copied `k3s.yaml` points at `https://127.0.0.1:6443`. Keep an SSH tunnel open in another
terminal (or through `autossh`), then export the kubeconfig:

```bash
ssh -N -L 6443:127.0.0.1:6443 root@<vps-ip>
export KUBECONFIG=$HOME/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml
kubectl get nodes
```

### 4. Install cert-manager

```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update
helm install cert-manager jetstack/cert-manager \
  --namespace cert-manager --create-namespace \
  --version v1.21.3 --set crds.enabled=true
kubectl -n cert-manager rollout status deployment/cert-manager --timeout=180s
kubectl -n cert-manager rollout status deployment/cert-manager-webhook --timeout=180s
```

### 5. Create the SOPS secrets

Follow `docs/secrets.md`; in short:

```bash
age-keygen -o ~/.config/sops/age/keys.txt
age-keygen -y ~/.config/sops/age/keys.txt    # recipient for .sops.yaml
# Fill every REPLACE_ME in kubernetes/overlays/hostinger/secrets.placeholder.yaml,
# including the two ghcr-pull-secret dockerconfigjson entries.
AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh
git checkout -- kubernetes/overlays/hostinger/secrets.placeholder.yaml
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
```

Commit `secrets.enc.yaml`; never commit the plaintext placeholders or the age private key.

### 6. Publish the images to GHCR

The overlay pins `ghcr.io/dariosoft/<service>:0.1.0` for every application and
`ghcr.io/dariosoft/minio` for object storage. Publish each service from its own repository (or
let the push to `main` do it) and the MinIO image from this repository:

```bash
for repo in fes-account-api fes-catalog-api fes-order-api fes-payment-api \
            fes-analytics-api fes-notifications-api fes-panel-api \
            fes-client-web fes-panel-web; do
  gh workflow run publish-image.yml -R Dariosoft/"$repo" --ref dev -f version=0.1.0
done
gh workflow run publish-minio.yml -R Dariosoft/fes-infra --ref dev \
  -f version=RELEASE.2025-10-15T17-29-55Z
docker manifest inspect ghcr.io/dariosoft/catalog-api:0.1.0
```

### 7. Apply the namespaces, secrets and overlay

```bash
export KUBECONFIG=$HOME/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
kubectl apply -f kubernetes/base/namespaces.yaml
sops -d kubernetes/overlays/hostinger/secrets.enc.yaml | kubectl apply -f -
kustomize build kubernetes/overlays/hostinger > /tmp/hostinger.yaml
kubectl apply --dry-run=server -f /tmp/hostinger.yaml
kubectl apply -f /tmp/hostinger.yaml
```

### 8. Wait for the topology jobs and rollouts

```bash
kubectl -n platform wait --for=condition=complete --timeout=300s job/rabbitmq-topology
kubectl -n platform wait --for=condition=complete --timeout=300s job/kafka-topology
kubectl -n platform rollout status statefulset/postgresql --timeout=300s
kubectl -n platform rollout status statefulset/rabbitmq --timeout=300s
kubectl -n platform rollout status statefulset/minio --timeout=300s
kubectl -n apps wait --for=condition=available deployment --all --timeout=600s
kubectl -n observability wait --for=condition=available deployment --all --timeout=600s
```

### 9. Point DNS and wait for the certificates

Create `A` records for `market`, `panel`, `api` and `grafana` pointing at the VPS IPv4 address.
cert-manager then issues the Let's Encrypt certificates through the Traefik HTTP-01 solver:

```bash
kubectl -n apps get ingress,certificate
kubectl -n observability get ingress,certificate
kubectl -n apps describe certificate friendly-e-shop-tls
kubectl -n observability describe certificate grafana-tls
```

If a Challenge stays pending after DNS resolves, delete it so cert-manager retries:

```bash
kubectl -n apps delete challenge --all
kubectl -n observability delete challenge --all
```

### 10. Access the deployed applications

Once both Certificates report `READY=True` and the pods are Ready, the overlay is publicly
reachable:

| URL | Application |
|---|---|
| https://market.friendly-e-shop.cloud | Storefront |
| https://panel.friendly-e-shop.cloud | Seller panel |
| https://api.friendly-e-shop.cloud/{accounts,catalog,orders,payments,panel} | APIs |
| https://grafana.friendly-e-shop.cloud | Grafana |

```bash
kubectl -n apps get pods
kubectl -n observability get pods
curl -sI https://market.friendly-e-shop.cloud
curl -sI https://panel.friendly-e-shop.cloud
curl -s https://api.friendly-e-shop.cloud/catalog/publication | head
```

Grafana's admin user is `admin`; the password is the `grafana-admin-password` key in the
`observability-secrets` Secret.

## Continuous deployment

After the first manual rollout, production is deployed by merging to `main` in
`fes-infra`. The workflow `.github/workflows/deploy-hostinger.yml` connects over
SSH, applies the overlay with the applications paused, ensures the MinIO buckets,
policies and dedicated users (`product-images` and `shop-images`), and resumes the
applications in batches. Application repositories publish an immutable
`sha-<commit>` image and open a pull request that pins it. See `docs/ci-cd.md` for
the branch model, the SSH deploy user and the required GitHub secrets.

PostgreSQL on Hostinger uses the Debian image (`postgres:18.4`) with `io_method=sync` and
TCP probes (`postgresql-startup-patch.yaml`). The Alpine variant's `postgres` UID (70) conflicts
with the manifest's `runAsUser: 999`, and its async I/O can hang the init. Keep this patch when the
base image changes.

Terraform is disabled by default because applying an enabled Hostinger VPS resource can purchase a subscription, while destroying it can cancel that subscription. Review the provider behavior and plan output before changing `enable_vps_provisioning`.
