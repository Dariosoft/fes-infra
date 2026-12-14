# Actualizar secretos en Hostinger

Guía corta para agregar, rotar o quitar secretos que consumen los pods de producción.

## Dónde vive cada cosa

| Archivo / secret | Qué es | ¿Se commitea? |
|---|---|---|
| `infra/kubernetes/overlays/hostinger/secrets.enc.yaml` | Fuente de verdad cifrada. El deploy de `main` la desencripta y la aplica. | Sí |
| `infra/.sops.yaml` | Recipient **público** de age (`age1...`). | Sí |
| `prod/hostinger/secrets.placeholder.yaml` | Copia local con valores reales en claro. | **No** |
| `prod/sops/keys.txt` / secret de GitHub `SOPS_AGE_KEY` | Clave **privada** de age. | **No** |

El workflow `Deploy to Hostinger` corre en cada push a `main` que toque `kubernetes/**` y aplica `secrets.enc.yaml` antes del overlay.

## Procedimiento

1. Actualizá los valores reales en tu copia local `prod/hostinger/secrets.placeholder.yaml`. Si agregás una key nueva, respetá el documento YAML que corresponde (`app-secrets`, `platform-secrets`, `observability-secrets` o `ghcr-pull-secret`).

2. Creá una rama desde `dev`:

   ```bash
   cd /Users/dariogutierrez/projects/friendly-e-shop/infra
   git fetch origin
   git checkout -b chore/update-hostinger-secrets origin/dev
   ```

3. Verificá que `.sops.yaml` tenga el recipient público real (no `age1REPLACE_WITH_YOUR_PUBLIC_RECIPIENT`):

   ```bash
   grep 'age:' .sops.yaml
   ```

4. Cifrá usando el archivo real como placeholder temporal y restaurá el placeholder del repo:

   ```bash
   cp ../prod/hostinger/secrets.placeholder.yaml \
     kubernetes/overlays/hostinger/secrets.placeholder.yaml

   AGE_RECIPIENT=age18e5tdf5v5r5nj9p2zf3zem5wlthv4fzzn8zncdefgwmtehs8r9dsax6a7l \
     ./scripts/secrets/encrypt.sh

   git checkout -- kubernetes/overlays/hostinger/secrets.placeholder.yaml
   ```

5. Verificá que el archivo cifrado no quedó con placeholders y que no haya secretos en claro en git:

   ```bash
   SOPS_AGE_KEY_FILE=../prod/sops/keys.txt \
     sops -d kubernetes/overlays/hostinger/secrets.enc.yaml \
     | grep -c 'REPLACE_'

   git status --short
   ```

   El `grep -c` debe devolver `0`. En `git status` solo deben aparecer `kubernetes/overlays/hostinger/secrets.enc.yaml` y, si cambió, `.sops.yaml`. Si aparece `secrets.placeholder.yaml`, no lo agregues.

6. Commiteá y pusheá:

   ```bash
   git add .sops.yaml kubernetes/overlays/hostinger/secrets.enc.yaml
   git commit -m "chore(secrets): update Hostinger secrets"
   git push -u origin chore/update-hostinger-secrets
   ```

7. Abrí y mergeá el PR a `dev`, y después promové `dev` a `main`:

   ```bash
   pr=$(gh pr create \
     --repo Dariosoft/fes-infra \
     --base dev --head chore/update-hostinger-secrets \
     --title "chore(secrets): update Hostinger secrets" \
     --body "Update encrypted Hostinger secrets")
   gh pr merge "$pr" --merge

   pr=$(gh pr create \
     --repo Dariosoft/fes-infra \
     --base main --head dev \
     --title "release: update Hostinger secrets" \
     --body "Release updated Hostinger secrets")
   gh pr merge "$pr" --merge
   ```

8. Esperá el deploy:

   ```bash
   gh run list --repo Dariosoft/fes-infra --workflow "Deploy to Hostinger" --limit 3
   ```

9. **Reiniciá los pods afectados.** El deploy aplica el Secret, pero los pods que ya estaban corriendo no vuelven a leer variables inyectadas por `secretKeyRef` hasta que se recrean:

   ```bash
   export KUBECONFIG=/Users/dariogutierrez/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml

   kubectl -n apps rollout restart deployment/account-api
   kubectl -n apps rollout status deployment/account-api
   ```

   Reemplazá `account-api` por cada Deployment cuyas variables hayan cambiado. Si el secreto es de plataforma (por ejemplo, una contraseña de PostgreSQL o MinIO), rotá primero la credencial real en el servicio y reiniciá el StatefulSet correspondiente con cuidado.

10. Verificá sin imprimir valores:

   ```bash
   kubectl -n apps get secret app-secrets -o jsonpath='{.data.NOMBRE_DE_LA_KEY}' \
     | base64 -d | grep -q 'REPLACE_' \
     && echo "sigue placeholder" || echo "ok"
   ```

## Si el deploy queda fallido

Para desbloquear el clúster sin esperar un nuevo deploy, podés aplicar los secretos reales desde tu archivo local:

```bash
cd /Users/dariogutierrez/projects/friendly-e-shop
export KUBECONFIG=/Users/dariogutierrez/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml
kubectl apply -f prod/hostinger/secrets.placeholder.yaml
```

Esto solo arregla el clúster de forma inmediata: **corregí igualmente `secrets.enc.yaml` en `main`** con el procedimiento anterior. Si relanzás el deploy sin corregir el archivo cifrado, el job vuelve a aplicar los placeholders.

Si el error es `illegal base64 data at input byte 7`, revisá que `ghcr-pull-secret` no tenga `REPLACE_GHCR_BASE64` y que `app-secrets` no tenga `REPLACE_ME`. Borrá el pod pendiente para que se recree con el secreto corregido:

```bash
kubectl -n apps delete pod -l app.kubernetes.io/name=account-api \
  --field-selector=status.phase=Pending
```

Si `encrypt.sh` falla, puede dejar `secrets.enc.yaml` vacío por la redirección; restáuralo antes de reintentar:

```bash
git checkout -- kubernetes/overlays/hostinger/secrets.enc.yaml
```
