# Hostinger: primer deploy (VPS existente)

Runbook conciso. Reemplazá `<TOKEN>`, `<VPS_ID>`, `<VPS_IP>` y `<AGE_PUBLIC_KEY>`.
No commitees `terraform.tfvars`, el kubeconfig, `secrets.placeholder.yaml` con valores reales
ni la age key privada.

## 0. Entorno

```bash
export HOSTINGER_API_TOKEN=<TOKEN>
export KUBECONFIG=~/.kube/friendly-e-shop.yaml
export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"
```

Exportá las variables (no `VAR=... cmd | cmd`): en un pipe solo se aplica al primer comando.

## 1. Terraform (import)

```bash
cd infra
terraform -chdir=terraform/hostinger init
# terraform.tfvars (gitignored): enable_vps_provisioning=true, plan/data_center_id/template_id,
# hostname, ssh_public_key (pública), root_password=null
terraform -chdir=terraform/hostinger import 'hostinger_vps.friendly_e_shop[0]' <VPS_ID>
terraform -chdir=terraform/hostinger state show 'hostinger_vps.friendly_e_shop[0]'
```

Si el plan quiere reemplazar por `plan`, usá el valor importado (ej. `"KVM 4"`):

```bash
terraform -chdir=terraform/hostinger plan -out=tfplan
terraform -chdir=terraform/hostinger apply tfplan
```

El provider 0.1.23 falla al adjuntar SSH keys; `main.tf` ya tiene
`ignore_changes = [ssh_key_ids, post_install_script_id]`. `terraform plan` debe quedar sin cambios.

## 2. K3s (manual: el post-install no corre en una VPS importada)

```bash
ssh root@<VPS_IP> 'bash -s' < terraform/hostinger/scripts/bootstrap-k3s.sh
ssh root@<VPS_IP> 'kubectl get nodes -o wide'   # Ready
```

## 3. kubeconfig + túnel

`~/.ssh/config`:

```
Host fes-vps
  HostName <VPS_IP>
  User root
  LocalForward 6443 127.0.0.1:6443
  ServerAliveInterval 30
  ServerAliveCountMax 3
```

```bash
brew install autossh
autossh -M 0 -f -N fes-vps
scp root@<VPS_IP>:/etc/rancher/k3s/k3s.yaml ~/.kube/friendly-e-shop.yaml
chmod 600 ~/.kube/friendly-e-shop.yaml
kubectl get nodes
```

## 4. cert-manager

```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update
helm install cert-manager jetstack/cert-manager \
  --namespace cert-manager --create-namespace \
  --version v1.21.3 --set crds.enabled=true
kubectl -n cert-manager rollout status deployment/cert-manager
kubectl -n cert-manager rollout status deployment/cert-manager-webhook
```

## 5. Secretos (SOPS)

```bash
age-keygen -o ~/.config/sops/age/keys.txt       # una vez
age-keygen -y ~/.config/sops/age/keys.txt       # public key
```

En `.sops.yaml`:

```yaml
creation_rules:
  - path_regex: kubernetes/overlays/hostinger/secrets\.(placeholder|enc)\.yaml$
    encrypted_regex: ^(data|stringData)$
    age: <AGE_PUBLIC_KEY>
```

```bash
# llenar secrets.placeholder.yaml (no commitear); incluye grafana-admin-password y ghcr-pull-secret
AGE_RECIPIENT=<AGE_PUBLIC_KEY> ./scripts/secrets/encrypt.sh
git checkout -- kubernetes/overlays/hostinger/secrets.placeholder.yaml
```

Para el deploy, el overlay no debe aplicar el placeholder: quitá
`- secrets.placeholder.yaml` de `kubernetes/overlays/hostinger/kustomization.yaml`.

```bash
kubectl apply -f kubernetes/base/namespaces.yaml
sops -d kubernetes/overlays/hostinger/secrets.enc.yaml | kubectl apply -f -
kubectl -n apps get secret app-secrets ghcr-pull-secret
kubectl -n platform get secret platform-secrets ghcr-pull-secret
kubectl -n observability get secret observability-secrets
```

## 6. DNS

Registros A → `<VPS_IP>`: `market`, `panel`, `api` y `grafana` de `friendly-e-shop.cloud`.

## 7. Aplicar el overlay

Las imágenes de GHCR deben existir antes (`ghcr.io/dariosoft/*:0.1.0`).

```bash
kustomize build kubernetes/overlays/hostinger > /tmp/hostinger.yaml
kubectl apply -f /tmp/hostinger.yaml

kubectl -n platform wait --for=condition=complete --timeout=300s job/rabbitmq-topology
kubectl -n platform wait --for=condition=complete --timeout=300s job/kafka-topology
kubectl -n apps get pods
```

## 8. Observabilidad

Grafana: `https://grafana.friendly-e-shop.cloud` (TLS `grafana-tls`, cert-manager) o
`make observability` (port-forward). Usuario `admin`, password en
`observability-secrets/grafana-admin-password`.

## 9. Bucket de MinIO

Con el platform arriba y los secretos aplicados:

```bash
./scripts/storage/ensure-bucket.sh
```

## 10. Backups

```bash
./scripts/databases/backup.sh   # accounts, catalog, orders, payments, analytics, notifications
```

Los dumps quedan en MinIO local; replicarlos fuera de la VPS para producción.

## Verificación

```bash
kubectl -n apps get ingress,certificate
kubectl -n observability get pods
curl -I https://market.friendly-e-shop.cloud
curl -I https://api.friendly-e-shop.cloud/actuator/health
```

## Notas

- Minikube sigue en `~/.kube/config`: sin `KUBECONFIG` exportado, `kubectl` apunta a Minikube.
- El kubeconfig contiene la clave admin del cluster: no commitear ni compartir. Si se filtró,
  reinstalar K3s (cluster vacío) o rotar certificados.
- En macOS SOPS no busca `~/.config` por defecto: por eso `SOPS_AGE_KEY_FILE`.
