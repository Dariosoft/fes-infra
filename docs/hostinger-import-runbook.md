# Hostinger: importar una VPS existente

Comandos usados para adoptar la VPS ya comprada y dejarla con K3s. Reemplazá
`<TOKEN>`, `<VPS_ID>` y `<VPS_IP>`. No commitees `terraform.tfvars` ni el kubeconfig.

## 1. Terraform (import)

```bash
export HOSTINGER_API_TOKEN=<TOKEN>
cd infra
terraform -chdir=terraform/hostinger init

# terraform.tfvars (gitignored):
#   enable_vps_provisioning = true
#   plan / data_center_id / template_id / hostname
#   ssh_public_key = "ssh-ed25519 AAAA..."   # pública de tu máquina
#   root_password  = null

terraform -chdir=terraform/hostinger import 'hostinger_vps.friendly_e_shop[0]' <VPS_ID>
terraform -chdir=terraform/hostinger state show 'hostinger_vps.friendly_e_shop[0]'
```

Si el plan propone **reemplazar** la VPS por `plan`, usá el valor importado (ej. `"KVM 4"`),
no el ID del catálogo:

```bash
terraform -chdir=terraform/hostinger plan -out=tfplan
terraform -chdir=terraform/hostinger apply tfplan
```

El provider `0.1.23` falla al adjuntar SSH keys (`404 .../public-keys`). En `main.tf`:

```hcl
lifecycle {
  prevent_destroy = true
  ignore_changes  = [ssh_key_ids, post_install_script_id]
  # precondition existente...
}
```

```bash
terraform -chdir=terraform/hostinger plan   # esperado: sin cambios
```

## 2. K3s (manual; el post-install no corre en una VPS importada)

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

# ~/.zshrc (arranque automático del túnel):
# pgrep -f 'autossh.*fes-vps' >/dev/null || autossh -M 0 -f -N fes-vps

KUBECONFIG=~/.kube/friendly-e-shop.yaml kubectl get nodes
```

## Notas

- Minikube sigue en `~/.kube/config`: `kubectl get nodes` sin `KUBECONFIG` apunta a Minikube.
- El kubeconfig contiene la clave admin del cluster: no commitear ni compartir. Si se filtró,
  reinstalar K3s (cluster vacío) o rotar certificados.
