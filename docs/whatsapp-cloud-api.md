# WhatsApp Cloud API

`notifications-api` envía notificaciones de pedidos por WhatsApp Cloud API o por email según
`shop_specs.contact_method`. Cuando el método es `email` reutiliza el SMTP existente (`SMTP_*`,
ver [`email-smtp.md`](email-smtp.md)) sin variables de entorno nuevas; cuando es `whatsapp` usa la
configuración `WHATSAPP_*` y el token de `app-secrets`.

Documentos relacionados: [`secrets.md`](secrets.md), [`hostinger-secrets.md`](hostinger-secrets.md),
[`email-smtp.md`](email-smtp.md), [`hostinger.md`](hostinger.md), [`validation.md`](validation.md).

La configuración declarativa vive en `kubernetes/base/notifications-api/deployment.yaml`; los
overlays solo aplican diferencias de entorno: Minikube sobrescribe `PUBLIC_STORE_BASE_URL` en
`kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml` y Hostinger sobrescribe los
valores reales de WhatsApp en `kubernetes/overlays/hostinger/notifications-api-env-patch.yaml`.

Nunca escribas tokens reales de WhatsApp Cloud API en este repositorio, en el placeholder de
Hostinger ni en la documentación.

## Cuenta y aplicación de WhatsApp Cloud API

1. Crea una cuenta de desarrollador en <https://developers.facebook.com> y una aplicación de tipo
   Business en el panel de Meta for Developers.
2. En la aplicación, agrega el producto **WhatsApp** y vincula un número de teléfono de WhatsApp
   Business. Meta muestra el **Phone Number ID** y el **WhatsApp Business Account ID**; anota el
   Phone Number ID.
3. Crea y aprueba las plantillas de mensaje en **WhatsApp Manager → Message templates**. La
   plantilla de pedidos usa el nombre `order_placed` y el idioma `es_AR` si coinciden con los
   valores de desarrollo; si el nombre o el idioma reales difieren, usa los valores reales.
4. Genera el token de acceso en la aplicación de Meta: en **App settings → Basic** o mediante un
   System User con permisos de WhatsApp. Usa el token temporal solo para pruebas; para producción
   usa un token de System User de larga duración.

## Token de acceso

El token se consume desde el secreto `app-secrets` en la clave `whatsapp-access-token` mediante
`secretKeyRef` (`WHATSAPP_ACCESS_TOKEN`). No lo pegues en manifiestos, variables de repositorio ni
documentos. En Minikube el valor versionado es `REPLACE_ME` y solo sirve para desarrollo local.

## Variables y valores

| Variable | Base / Minikube (desarrollo) | Hostinger |
|----------|------------------------------|-----------|
| `ACCOUNT_API_BASE_URL` | `http://account-api.apps.svc.cluster.local:8080` | `http://account-api.apps.svc.cluster.local:8080` |
| `PUBLIC_STORE_BASE_URL` | `https://market.friendly-e-shop.duckdns.org` | `https://market.friendly-e-shop.cloud` |
| `WHATSAPP_API_BASE_URL` | `https://graph.facebook.com` | `https://graph.facebook.com` |
| `WHATSAPP_PHONE_NUMBER_ID` | `REPLACE_ME` | Valor real de Meta (documentado por el operador; el parche usa `REPLACE_ME` hasta confirmarlo) |
| `WHATSAPP_TEMPLATE_NAME` | `order_placed` | `order_placed` (sobrescribir si el valor real difiere) |
| `WHATSAPP_TEMPLATE_LANGUAGE` | `es_AR` | `es_AR` (sobrescribir si el valor real difiere) |
| `WHATSAPP_ACCESS_TOKEN` | `secretKeyRef` a `app-secrets/whatsapp-access-token` (`REPLACE_ME` local) | `secretKeyRef` a `app-secrets/whatsapp-access-token` (cifrado con SOPS) |

Los valores reales de `WHATSAPP_PHONE_NUMBER_ID` y de la plantilla en Hostinger se toman del panel
de Meta; no se inventan en el repositorio. Si el nombre o idioma de plantilla reales difieren de
`order_placed`/`es_AR`, se sobrescriben en
`kubernetes/overlays/hostinger/notifications-api-env-patch.yaml`.

## Arranque y envío

Las variables `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` son obligatorias al
arranque de `notifications-api`; si faltan o son inválidas, el pod no inicia. Ambos overlays
heredan de la base las variables comunes y aplican solo sus diferencias de entorno.

`notifications-api` lee `shop_specs.contact_method`: con `email` envía usando el SMTP existente sin
variables nuevas; con `whatsapp` usa `WHATSAPP_API_BASE_URL`, `WHATSAPP_PHONE_NUMBER_ID`,
`WHATSAPP_TEMPLATE_NAME`, `WHATSAPP_TEMPLATE_LANGUAGE` y `WHATSAPP_ACCESS_TOKEN`.

## Actualización del secreto con SOPS

El placeholder versionado `kubernetes/overlays/hostinger/secrets.placeholder.yaml` solo contiene
`REPLACE_ME`. La fuente de verdad cifrada es
`kubernetes/overlays/hostinger/secrets.enc.yaml`, que conserva `whatsapp-access-token` cifrado con
el placeholder `REPLACE_ME` hasta que el operador cargue el token real. Si falta el token real no se
inventan valores: el operador debe reemplazarlo, recifrarlo y aplicarlo antes de un deploy real.

El procedimiento completo de secretos de Hostinger está en
[`hostinger-secrets.md`](hostinger-secrets.md); para `whatsapp-access-token`:

1. Completa el token real en tu copia local `prod/hostinger/secrets.placeholder.yaml` bajo
   `app-secrets.stringData.whatsapp-access-token` (nunca en el archivo versionado).
2. Cifra con SOPS usando el recipient público de `.sops.yaml` y restaura el placeholder versionado:

   ```bash
   cp ../prod/hostinger/secrets.placeholder.yaml \
     kubernetes/overlays/hostinger/secrets.placeholder.yaml

   AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh

   git checkout -- kubernetes/overlays/hostinger/secrets.placeholder.yaml
   ```

3. Comprueba que la clave existe cifrada y que el archivo no tiene tokens en claro:

   ```bash
   grep -q 'whatsapp-access-token: ENC\[' kubernetes/overlays/hostinger/secrets.enc.yaml
   SOPS_AGE_KEY_FILE=../prod/sops/keys.txt \
     sops -d kubernetes/overlays/hostinger/secrets.enc.yaml \
     | grep -q 'REPLACE_ME' && echo "quedan placeholders" || echo "ok"
   git status --short
   ```

   En `git status` solo debe aparecer `kubernetes/overlays/hostinger/secrets.enc.yaml` (y
   `.sops.yaml` si cambió el recipient). Si aparece `secrets.placeholder.yaml`, no lo agregues.
4. Commitea únicamente `secrets.enc.yaml` (y `.sops.yaml` si cambió) y despliega según
   [`hostinger-secrets.md`](hostinger-secrets.md): el workflow **Deploy to Hostinger** descifra
   `secrets.enc.yaml` y lo aplica antes del overlay. No se despliega el placeholder.

## Reinicio de pods y verificación

El deploy aplica el Secret actualizado, pero `notifications-api` no relee las variables inyectadas
por `secretKeyRef` hasta que se recrean sus pods. Usa el kubeconfig de Hostinger indicado en
[`hostinger-secrets.md`](hostinger-secrets.md):

```bash
export KUBECONFIG=/Users/dariogutierrez/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml

kubectl -n apps rollout restart deployment/notifications-api
kubectl -n apps rollout status deployment/notifications-api
```

Verifica sin imprimir valores que `whatsapp-access-token` existe y ya no es `REPLACE_ME`:

```bash
kubectl -n apps get secret app-secrets -o jsonpath='{.data.whatsapp-access-token}' \
  | base64 -d | grep -q 'REPLACE_' \
  && echo "sigue placeholder" || echo "ok"
```

Verificación del `env` del pod (sin exponer valores sensibles):

```bash
# Hostinger: muestra solo nombres de variables WhatsApp y oculta sus valores.
kubectl -n apps exec deployment/notifications-api -- \
  sh -c 'env | grep "^WHATSAPP_" | sed -E "s/=.*/=<set>/"'
```

Comprueba que no se versiona el token en claro:

```bash
./scripts/checks/secret-hygiene.sh
git grep -nE 'whatsapp-access-token:' -- kubernetes \
  | grep -vE 'overlays/minikube/resources/secrets.yaml|secrets\.placeholder\.yaml|\.enc\.yaml$' \
  || echo "sin token de WhatsApp en claro"
```

`whatsapp-access-token` solo puede aparecer con `REPLACE_ME` en el overlay de Minikube y en el
placeholder, y cifrado en `secrets.enc.yaml`.
