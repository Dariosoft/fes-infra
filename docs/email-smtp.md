# Email SMTP — Brevo y Mailpit local

`notifications-api` envía correo transaccional con Brevo en Hostinger y captura los correos con
Mailpit en Minikube. Este documento cubre la configuración manual que no vive en el código: la
cuenta de Brevo, la clave SMTP, el DNS del dominio y el uso local de Mailpit.

Documentos relacionados: [`secrets.md`](secrets.md), [`hostinger-secrets.md`](hostinger-secrets.md),
[`hostinger.md`](hostinger.md), [`validation.md`](validation.md).

La configuración declarativa vive en `kubernetes/base/notifications-api/deployment.yaml`; el
overlay de Minikube solo sobrescribe el destino local con
`kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml`.

| Pieza | Valor |
|-------|-------|
| SMTP host (Hostinger) | `smtp-relay.brevo.com` |
| SMTP port (Hostinger) | `587` |
| STARTTLS (Hostinger) | `true` |
| Remitente | `no-reply@friendly-e-shop.cloud` |
| Nombre del remitente | `Friendly E-Shop` |
| Credenciales (Hostinger) | `smtp-username` / `smtp-password` en `app-secrets` (cifradas con SOPS) |
| SMTP local (Minikube) | `mailpit.platform.svc.cluster.local:1025`, sin auth, STARTTLS `false` |
| UI local (Minikube) | `http://mailpit.friendly-e-shop.test` |

Nunca escribas credenciales SMTP reales en este repositorio ni en `secrets.enc.yaml` en claro.

## Cuenta de Brevo

1. Crea la cuenta en <https://www.brevo.com> y confirma el correo de registro.
2. Completa la solicitud de cuenta de correo transaccional. Brevo puede revisar y aprobar la
   cuenta antes de habilitar el envío; espera la confirmación en el panel o en el correo.
3. En **Senders, Domains & Dedicated IPs** agrega y verifica el dominio `friendly-e-shop.cloud`
   (y, si aplica, el remitente `no-reply@friendly-e-shop.cloud`). La verificación exige publicar
   los registros DNS que Brevo muestra; ver la sección de DNS más abajo.
4. Consideraciones del plan gratuito: tiene un límite diario de envíos, incluye la marca de
   Brevo en los correos y no ofrece IP dedicada. Revisa los límites vigentes en el panel de
   Brevo antes de un lanzamiento y configura alertas si el volumen transaccional crece.

## Clave SMTP de Brevo

1. En el panel de Brevo entra a **SMTP & API** y abre la pestaña **SMTP**.
2. Genera una clave SMTP. Brevo muestra el **usuario SMTP** (login) y la **clave**; copia ambos
   directamente desde el panel. No los pegues en archivos versionados.
3. Esos dos valores son los que el operador carga en `app-secrets` de Hostinger:
   - `smtp-username`: usuario SMTP de Brevo.
   - `smtp-password`: clave SMTP de Brevo.
4. La base de `notifications-api` los consume por `secretKeyRef` (`SMTP_USERNAME` y
   `SMTP_PASSWORD`); el resto de la conexión ya está declarado en la base:

   | Variable | Valor en Hostinger |
   |----------|--------------------|
   | `SMTP_HOST` | `smtp-relay.brevo.com` |
   | `SMTP_PORT` | `587` |
   | `SMTP_STARTTLS` | `true` |
   | `SMTP_FROM` | `no-reply@friendly-e-shop.cloud` |
   | `SMTP_FROM_NAME` | `Friendly E-Shop` |
   | `SMTP_USERNAME` | `secretKeyRef` a `app-secrets/smtp-username` |
   | `SMTP_PASSWORD` | `secretKeyRef` a `app-secrets/smtp-password` |

En Minikube `notifications-api` apunta a Mailpit y no recibe `SMTP_USERNAME` ni
`SMTP_PASSWORD`; las claves existen en `app-secrets` local con valores de desarrollo que no
deben reutilizarse fuera del clúster.

## DNS del dominio: SPF, DKIM y DMARC

Brevo entrega los valores exactos en **Senders, Domains & Dedicated IPs → dominio
`friendly-e-shop.cloud` → configuración DNS**. Copia esos valores tal como aparecen en el panel;
no los inventes ni los tomes de este documento. Según lo que muestre Brevo, los registros suelen
ser de este tipo:

- **SPF**: registro `TXT` en la raíz `friendly-e-shop.cloud` con el valor que Brevo indique.
- **DKIM**: uno o más registros `TXT`/`CNAME` en `<selector>._domainkey.friendly-e-shop.cloud`,
  usando el selector y el valor exactos que Brevo muestre.
- **DMARC**: registro `TXT` en `_dmarc.friendly-e-shop.cloud` con la política que acuerdes con
  Brevo (por ejemplo, empezar en observación y endurecer después).

Verifica la publicación con `dig` (reemplaza `<selector>` por el selector real de Brevo):

```bash
dig +short TXT friendly-e-shop.cloud
dig +short TXT <selector>._domainkey.friendly-e-shop.cloud
dig +short TXT _dmarc.friendly-e-shop.cloud
```

Los valores deben coincidir exactamente con los del panel de Brevo y propagarse según el TTL de
cada registro. No apliques registros DNS reales desde este repositorio; el procedimiento es
manual en el proveedor de DNS.

## Mailpit local (Minikube)

Mailpit solo existe en el overlay de Minikube, en el namespace `platform`, y no se despliega en
Hostinger. Captura los correos en memoria/almacenamiento efímero: al reiniciar el pod se pierden.

- **UI**: `http://mailpit.friendly-e-shop.test`. Ejecuta:

  ```bash
  make tunnel
  ```

  `make tunnel` mapea `mailpit.friendly-e-shop.test` (junto con los demás hosts locales) a
  `127.0.0.1` en `/etc/hosts` y reenvía el Ingress local. También lo recuerda
  `make minikube-create` y el `README.md`.

- **SMTP interno**: `mailpit.platform.svc.cluster.local:1025`, sin usuario ni contraseña y con
  STARTTLS desactivado. `notifications-api` en Minikube ya recibe esa configuración mediante el
  parche del overlay.
- **Acceso de red**: solo `apps` puede alcanzar TCP `1025` (SMTP) y solo `ingress-nginx` puede
  alcanzar TCP `8025` (UI). El puerto `1025` no se publica por Ingress ni fuera del clúster.
- **Alternativa con port-forward** (sin `make tunnel` ni `/etc/hosts`):

  ```bash
  kubectl -n platform port-forward service/mailpit 8025:8025
  # abre http://127.0.0.1:8025
  ```

  Si necesitas probar SMTP desde tu máquina, reenvía también el puerto `1025`:

  ```bash
  kubectl -n platform port-forward service/mailpit 1025:1025
  ```

Los correos enviados por los servicios en Minikube aparecen en la UI de Mailpit sin salir a
Internet.

## Actualización de secretos SMTP en Hostinger (SOPS)

El placeholder versionado `kubernetes/overlays/hostinger/secrets.placeholder.yaml` solo contiene
`REPLACE_ME`. La fuente de verdad cifrada es
`kubernetes/overlays/hostinger/secrets.enc.yaml`, que no se modifica hasta que el operador tenga
las credenciales SMTP reales de Brevo. Si faltan, no se inventan valores.

El procedimiento completo de secretos de Hostinger está en
[`hostinger-secrets.md`](hostinger-secrets.md); para las claves SMTP:

1. Completa `smtp-username` y `smtp-password` reales en tu copia local
   `prod/hostinger/secrets.placeholder.yaml` (nunca en el archivo versionado).
2. Copia esa copia local sobre el placeholder temporal, cifra y restaura el placeholder:

   ```bash
   cp ../prod/hostinger/secrets.placeholder.yaml \
     kubernetes/overlays/hostinger/secrets.placeholder.yaml

   AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh

   git checkout -- kubernetes/overlays/hostinger/secrets.placeholder.yaml
   ```

3. Comprueba que el archivo cifrado no conserva placeholders:

   ```bash
   SOPS_AGE_KEY_FILE=../prod/sops/keys.txt \
     sops -d kubernetes/overlays/hostinger/secrets.enc.yaml \
     | grep -q 'REPLACE_' && echo "quedan placeholders" || echo "ok"
   ```

   También puedes verificar que las claves SMTP existen sin imprimir su valor:

   ```bash
   for key in smtp-username smtp-password; do
     SOPS_AGE_KEY_FILE=../prod/sops/keys.txt \
       sops -d kubernetes/overlays/hostinger/secrets.enc.yaml \
       | yq -r ".stringData[\"$key\"] // empty" | sed -E 's/.+/<definido>/' \
       | grep -q '<definido>' && echo "$key: definido" || echo "$key: ausente"
   done
   ```

   El `grep -q 'REPLACE_'` debe devolver `ok`. Revisa `git status --short`: solo debe aparecer
   `kubernetes/overlays/hostinger/secrets.enc.yaml` (y `.sops.yaml` si cambió el recipient). Si
   aparece `secrets.placeholder.yaml`, no lo agregues.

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

Verifica sin imprimir valores que las claves SMTP existen y ya no son `REPLACE_ME`:

```bash
for key in smtp-username smtp-password; do
  kubectl -n apps get secret app-secrets -o jsonpath="{.data.${key}}" \
    | base64 -d | grep -q 'REPLACE_' \
    && echo "$key: sigue placeholder" || echo "$key: ok"
done
```

Verificación del `env` del pod (sin exponer valores sensibles):

```bash
# Hostinger: muestra solo nombres de variables SMTP y oculta sus valores.
kubectl -n apps exec deployment/notifications-api -- \
  sh -c 'env | grep "^SMTP_" | sed -E "s/=.*/=<set>/"'
```

En Minikube los valores locales se pueden revisar directo y no deben incluir
`SMTP_USERNAME`/`SMTP_PASSWORD`:

```bash
kubectl -n apps exec deployment/notifications-api -- sh -c 'env | grep "^SMTP_"'
```

Verificación de Mailpit local (API y UI):

```bash
kubectl -n platform get pod -l app.kubernetes.io/name=mailpit
kubectl -n platform port-forward service/mailpit 8025:8025
curl -s http://127.0.0.1:8025/api/v1/messages
# UI: http://mailpit.friendly-e-shop.test (con make tunnel)
```

Comprueba que no se versionan credenciales SMTP en claro:

```bash
./scripts/checks/secret-hygiene.sh
git grep -nE 'smtp-(username|password):' -- kubernetes \
  | grep -vE 'overlays/minikube/resources/secrets.yaml|secrets\.placeholder\.yaml|\.enc\.yaml$' \
  || echo "sin credenciales SMTP en claro"
```

`smtp-username`/`smtp-password` solo pueden aparecer con valores locales en el overlay de
Minikube y como `REPLACE_ME` en el placeholder; en Hostinger viajan cifradas en
`secrets.enc.yaml`.
