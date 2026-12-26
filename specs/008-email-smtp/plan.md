# Plan 008 — Configuración SMTP de Brevo, Mailpit local y secretos de email

## Resumen

Entregar a `notifications-api` la configuración SMTP en la base compartida con los valores de producción de Brevo (`smtp-relay.brevo.com:587`, STARTTLS activo, remitente `no-reply@friendly-e-shop.cloud` / `Friendly E-Shop`) y usuario/contraseña desde `app-secrets` (`smtp-username`, `smtp-password`). En Minikube, un parche del overlay sobrescribe host, puerto y STARTTLS para apuntar a Mailpit (`mailpit.platform.svc.cluster.local:1025`, STARTTLS desactivado) y elimina la autenticación SMTP. Mailpit se despliega únicamente en el overlay de Minikube, en el namespace `platform`, con SMTP `1025`, UI `8025`, Ingress `mailpit.friendly-e-shop.test` y NetworkPolicy acotada; Hostinger no lo incluye. Las claves SMTP se añaden a `app-secrets` local con valores solo de desarrollo y al placeholder de Hostinger con `REPLACE_ME`, sin tocar `secrets.enc.yaml`. Se documenta el procedimiento manual en `docs/email-smtp.md` y se referencia desde `docs/secrets.md`. No hay cambios de código de aplicación, Terraform ni CI/CD.

## Decisiones de diseño

- **Valores de producción en la base.** La base de `notifications-api` declara las siete variables SMTP con los valores de Brevo para `SMTP_HOST`, `SMTP_PORT`, `SMTP_STARTTLS`, `SMTP_FROM` y `SMTP_FROM_NAME`, y las credenciales por `secretKeyRef` a `app-secrets`. Hostinger hereda la base sin parche SMTP.
- **Minikube solo sobrescribe lo local.** El overlay de Minikube aplica un parche estratégico de `env` en `patches/notifications-api/env-patch.yaml` con host, puerto y STARTTLS de Mailpit. Para "sin auth" se eliminan las entradas `SMTP_USERNAME` y `SMTP_PASSWORD` del contenedor en ese parche (`$patch: delete` por clave `name`), conservando las claves en `app-secrets` local por contrato sin enviarlas a la aplicación.
- **Mailpit fuera de la base.** Mailpit vive solo en recursos del overlay de Minikube (`resources/mailpit.yaml` y la NetworkPolicy en `resources/network-policies.yaml`), no en `kubernetes/base/platform`, para que el render de Hostinger no lo contenga.
- **Postura de seguridad de Mailpit.** Deployment no root, `seccompProfile: RuntimeDefault`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem` con `emptyDir` en `/tmp`, límites/requests y sondas HTTP; imagen con tag fijo (nunca `latest`).
- **Secretos sin valores reales.** Minikube usa valores locales obvios y no productivos; Hostinger mantiene `REPLACE_ME` en `secrets.placeholder.yaml`. `secrets.enc.yaml` no se modifica; el operador completa, cifra y aplica siguiendo `docs/email-smtp.md` y `docs/hostinger-secrets.md`.
- **Sin Terraform ni CI/CD.** Todo es Kustomize, secretos del overlay, documentación y un ajuste de pista de mapeo de hosts en la preparación local.

## Estado de partida

- `kubernetes/base/notifications-api/deployment.yaml` ya declara variables de base de datos, Kafka, RabbitMQ y telemetría; **no** tiene variables `SMTP_*`. Conserva `serviceAccountName`, `initContainers`, probes, límites y `securityContext`.
- `kubernetes/overlays/minikube/patches/notifications-api/` contiene `debug.yaml` y `live.yaml`, pero no existe `env-patch.yaml`. `kubernetes/overlays/minikube/kustomization.yaml` no referencia parche de entorno para `notifications-api`.
- `kubernetes/overlays/minikube/resources/` contiene `secrets.yaml`, `ingress.yaml`, `network-policies.yaml` y `observability-local.yaml`, sin Mailpit.
- `kubernetes/overlays/minikube/resources/network-policies.yaml` define `apps-ingress` y `observability-from-ingress`; `kubernetes/base/platform/network-policies.yaml` define `platform-ingress` (apps/platform a puertos concretos y observability sin puertos). No hay regla para Mailpit `1025`/`8025`.
- `kubernetes/overlays/hostinger/kustomization.yaml` usa `../../base` y sus propios parches/recurso; no incluye recursos de Mailpit.
- `kubernetes/overlays/minikube/resources/secrets.yaml` contiene `app-secrets` con claves locales existentes; `kubernetes/overlays/hostinger/secrets.placeholder.yaml` contiene `app-secrets` con `REPLACE_ME`. Ninguno tiene `smtp-username`/`smtp-password`.
- `scripts/checks/consistency.py` exige que cada `secretKeyRef` de la base exista en `secrets.placeholder.yaml` de Hostinger; las claves SMTP nuevas deben añadirse al placeholder o `make consistency` falla.
- `scripts/checks/secret-hygiene.sh` solo admite `stringData` en claro en el overlay de Minikube y en el placeholder; `secrets.enc.yaml` debe seguir cifrado.
- `scripts/cluster/create.sh` imprime la pista de mapeo de hosts local; `README.md` lista endpoints locales y el mapeo a `/etc/hosts`.
- `docs/secrets.md` describe el flujo de secretos de Hostinger; no existe `docs/email-smtp.md`.
- `policy/k8s.rego` exige en ambos overlays límites, requests, `readinessProbe`, `runAsNonRoot: true`, sin privileged/hostNetwork/hostPID, tag explícito y no `latest`; `policy/production.rego` solo aplica a Hostinger (sin `hostPath` y con `livenessProbe`).

## Alcance y límites

**En alcance (repositorio `infra`):**

- Variables SMTP de `notifications-api` en la base con valores de producción y credenciales por `secretKeyRef`.
- Parche de Minikube para host/puerto/STARTTLS de Mailpit y sin autenticación SMTP.
- Mailpit solo en Minikube: Deployment, Service, Ingress `mailpit.friendly-e-shop.test`, NetworkPolicy de `1025` desde `apps` y `8025` desde ingress, y pista de mapeo de hosts local.
- Claves `smtp-username`/`smtp-password` en `app-secrets` de Minikube y en `secrets.placeholder.yaml` de Hostinger con `REPLACE_ME`; sin tocar `secrets.enc.yaml`.
- Documentación manual en `docs/email-smtp.md` y referencia desde `docs/secrets.md`.
- Validación con `make verify` y comprobación operativa en Minikube cuando esté disponible.

**Fuera de alcance (respeta la spec):**

- Implementar el envío SMTP, plantillas, reintentos, DLQ, rebotes o adaptador de email en `notifications-api` u otras apps.
- Conectar notificaciones de vendedor/comprador o cambiar contratos/eventos de las aplicaciones.
- Crear la cuenta real de Brevo, cambiar dominio o aplicar DNS real desde el repositorio.
- Escribir credenciales reales en git, modificar `secrets.enc.yaml` con valores reales o recifrarlo en este corte.
- Desplegar Mailpit en Hostinger o en la base compartida.
- Exponer SMTP `1025` fuera del clúster o persistir correos de Mailpit.
- Cambios de Terraform, CI/CD, código de aplicación, Ingress de producción o secretos de otros servicios.

## Skills y convenciones a respetar

- **k8s-manifest-generator / base+overlay:** variables SMTP comunes y valores de producción en `kubernetes/base/notifications-api/deployment.yaml`; Minikube solo añade un parche de `env` en su carpeta de proyecto. Mailpit se declara en recursos del overlay de Minikube, sin duplicar el Deployment de `notifications-api` ni copiar manifiestos a Hostinger. Se conservan probes, límites, `readOnlyRootFilesystem`, `runAsNonRoot` y `seccompProfile` existentes.
- **k8s-custom-good-practices:** el parche de Minikube va en `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml` y se registra en `kubernetes/overlays/minikube/kustomization.yaml`; no se inventa carpeta `live/` ni se mueve lógica al `Makefile`. Los recursos nuevos de Minikube se registran en su `kustomization.yaml` como recursos existentes.
- **secrets-management / `docs/secrets.md`:** Minikube usa valores locales no productivos; Hostinger usa `secrets.placeholder.yaml` con `REPLACE_ME` y el operador re-cifra con `scripts/secrets/encrypt.sh`. Nunca se versionan credenciales reales ni la clave age privada; `secret-hygiene.sh` debe seguir en verde.
- **deployment-pipeline-design / `docs/ci-cd.md`:** no hay cambio de pipeline. Las claves nuevas viajan dentro de `app-secrets`; el deploy de Hostinger aplica `secrets.enc.yaml` antes del overlay. El gate de calidad es `make verify` (validate + lint + policy + consistency).
- **Terraform:** sin cambios; no aplican cambios de `terraform/` ni de módulos.
- **Políticas (`policy/`):** Mailpit debe cumplir `k8s.rego` en Minikube; no se añade a Hostinger para no exigirle la postura de producción ni exponerlo. No se modifica `policy/`.

## Desglose técnico por RF

### 1. Variables SMTP en la base de `notifications-api` (RF-1, RF-2, RF-3, RF-4, RF-5, RF-6, RF-7, RF-8, RF-9, RF-10, RF-11, RF-12, RF-13, RF-14, RF-41)

1. En `kubernetes/base/notifications-api/deployment.yaml`, en el contenedor `notifications-api`, añadir a `env` (sin reescribir las existentes):
   - `SMTP_HOST` con `value: smtp-relay.brevo.com` (RF-1, RF-10).
   - `SMTP_PORT` con `value: "587"` (RF-2, RF-11).
   - `SMTP_USERNAME` con `valueFrom.secretKeyRef: {name: app-secrets, key: smtp-username}` (RF-3, RF-8).
   - `SMTP_PASSWORD` con `valueFrom.secretKeyRef: {name: app-secrets, key: smtp-password}` (RF-4, RF-9).
   - `SMTP_FROM` con `value: no-reply@friendly-e-shop.cloud` (RF-5, RF-13).
   - `SMTP_FROM_NAME` con `value: Friendly E-Shop` (RF-6, RF-14).
   - `SMTP_STARTTLS` con `value: "true"` (RF-7, RF-12).
2. Los valores de producción viven en la base; Hostinger los hereda sin parche SMTP propio (RF-10 a RF-14, RF-41). No se duplican entradas SMTP en `kubernetes/overlays/hostinger/`.
3. Mantener intactos `DATABASE_*`, `KAFKA_BOOTSTRAP_SERVERS`, `RABBITMQ_*`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`, probes, recursos y seguridad (RF-41).
4. No introducir credenciales literales: usuario y contraseña siempre por `secretKeyRef` (RF-8, RF-9, RF-32).

### 2. Parche SMTP y sin autenticación en Minikube (RF-15, RF-16, RF-17, RF-18, RF-41)

1. Crear `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml` (formato de parche estratégico, igual que los `env-patch.yaml` existentes de otros proyectos) para el Deployment `notifications-api` en namespace `apps`, contenedor `notifications-api`:
   - Sobrescribir `SMTP_HOST` con `mailpit.platform.svc.cluster.local` (RF-15).
   - Sobrescribir `SMTP_PORT` con `"1025"` (RF-16).
   - Sobrescribir `SMTP_STARTTLS` con `"false"` (RF-17).
   - Eliminar las entradas `SMTP_USERNAME` y `SMTP_PASSWORD` heredadas de la base usando `$patch: delete` con la clave de merge `name`, de modo que el contenedor local no reciba autenticación SMTP (RF-18). No se añaden valores `valueFrom` locales para esas variables.
2. Conservar `SMTP_FROM` y `SMTP_FROM_NAME` heredados de la base; no hace falta sobrescribirlos en Minikube.
3. Registrar el parche en `kubernetes/overlays/minikube/kustomization.yaml` bajo `patches:`, siguiendo el patrón de `patches/<proyecto>/env-patch.yaml` (RF-41). No tocar `patches/notifications-api/debug.yaml` ni `live.yaml`.
4. Verificar con `kustomize build` que el `env` final de Minikube conserva las variables previas, tiene los tres valores locales y no contiene `SMTP_USERNAME`/`SMTP_PASSWORD`; el de Hostinger conserva los valores de Brevo y ambos `secretKeyRef`.

### 3. Mailpit solo en Minikube: Deployment, Service, Ingress y mapeo de hosts (RF-19, RF-20, RF-21, RF-22, RF-23, RF-27, RF-42)

1. Crear `kubernetes/overlays/minikube/resources/mailpit.yaml` con recursos en namespace `platform`:
   - **Deployment `mailpit`** con labels `app.kubernetes.io/name: mailpit` y `app.kubernetes.io/part-of: friendly-e-shop`, una réplica, imagen fijada a una versión concreta de Mailpit (tag explícito, nunca `latest`), puertos `smtp/1025` y `http/8025`, sin autenticación SMTP configurada (sin `MP_SMTP_AUTH*`) y sin persistencia (sin PVC; almacenamiento efímero aceptable en local) (RF-19, RF-20, RF-21).
   - `securityContext` del pod: `runAsNonRoot: true`, `runAsUser`/`runAsGroup`/`fsGroup` no root, `seccompProfile: {type: RuntimeDefault}`; contenedor: `allowPrivilegeEscalation: false`, `capabilities: {drop: [ALL]}`, `readOnlyRootFilesystem: true` con volumen `emptyDir` en `/tmp` (RF-42).
   - `readinessProbe` y `livenessProbe` HTTP sobre el puerto `http`/`8025` (endpoint de salud de Mailpit), `resources.requests` y `resources.limits` de CPU y memoria (RF-42, cumplimiento de `policy/k8s.rego`).
   - **Service `mailpit`** en namespace `platform` con selector `app.kubernetes.io/name: mailpit` y puertos nombrados `smtp/1025` y `http/8025` (RF-20, RF-21).
   - **Ingress `mailpit`** en namespace `platform`, `ingressClassName: nginx`, host `mailpit.friendly-e-shop.test` con path `/` hacia Service `mailpit` puerto `8025` (RF-22). Sin TLS ni redirección forzada, coherente con el resto de hosts `.test` locales.
2. Registrar `resources/mailpit.yaml` en `kubernetes/overlays/minikube/kustomization.yaml` (RF-19, RF-22). No añadir nada de Mailpit a `kubernetes/base/platform` ni a `kubernetes/overlays/hostinger`; verificar que el render de Hostinger no contiene recursos `mailpit` (RF-23).
3. Añadir la pista de mapeo local:
   - En `scripts/cluster/create.sh`, incluir `mailpit.friendly-e-shop.test` en la línea `log_info "127.0.0.1 ..."` junto a los hosts existentes (RF-27).
   - En `README.md`, añadir el endpoint `Mailpit | http://mailpit.friendly-e-shop.test` en la tabla de endpoints locales y sumar `mailpit.friendly-e-shop.test` a la lista de hosts que se mapean a `127.0.0.1` en `/etc/hosts` (RF-27).

### 4. NetworkPolicy de Mailpit en Minikube (RF-24, RF-25, RF-26)

1. En `kubernetes/overlays/minikube/resources/network-policies.yaml`, añadir una NetworkPolicy `mailpit-ingress` en namespace `platform` con `podSelector: {matchLabels: {app.kubernetes.io/name: mailpit}}` y `policyTypes: [Ingress]`:
   - Regla desde `namespaceSelector` `kubernetes.io/metadata.name: apps` hacia TCP `1025` (RF-24).
   - Regla desde `namespaceSelector` `kubernetes.io/metadata.name: ingress-nginx` hacia TCP `8025` (RF-25).
2. No permitir `ingress-nginx` hacia `1025` ni exponer `1025` mediante Ingress o Service externo; el único Ingress de Mailpit apunta a `8025` (RF-26).
3. No modificar `kubernetes/base/platform/network-policies.yaml` ni las políticas de Hostinger; la política nueva es exclusiva del overlay de Minikube (RF-23, RF-24, RF-25).
4. Verificar con `kustomize build` que la política existe solo en Minikube y que el Ingress de Mailpit no referencia el puerto `1025` (RF-26).

### 5. Secretos SMTP locales y placeholder de Hostinger (RF-28, RF-29, RF-30, RF-31, RF-32, RF-33, RF-34)

1. **Minikube:** en `kubernetes/overlays/minikube/resources/secrets.yaml`, dentro de `app-secrets`, añadir:
   - `smtp-username` con un valor local explícitamente no productivo (por ejemplo `local-smtp-user`) (RF-28).
   - `smtp-password` con un valor local explícitamente no productivo (por ejemplo `local-smtp-password`) (RF-29).
   Aunque Minikube no envía auth a Mailpit, las claves existen en `app-secrets` por el contrato del issue y no se reutilizan en producción.
2. **Hostinger:** en `kubernetes/overlays/hostinger/secrets.placeholder.yaml`, dentro de `app-secrets`, añadir:
   - `smtp-username: REPLACE_ME` (RF-30).
   - `smtp-password: REPLACE_ME` (RF-31).
   Esto mantiene `scripts/checks/consistency.py` en verde para los `secretKeyRef` de la base (RF-43).
3. No modificar `kubernetes/overlays/hostinger/secrets.enc.yaml`, no añadir credenciales reales y no introducir `stringData` en claro fuera del overlay de Minikube y del placeholder (RF-32, RF-33). No añadir las claves a `platform-secrets` ni a `observability-secrets`.
4. Documentar en `docs/email-smtp.md` que el operador debe completar las claves reales en su copia local, cifrar y regenerar `secrets.enc.yaml` con `AGE_RECIPIENT=... ./scripts/secrets/encrypt.sh`, restaurar el placeholder y desplegar según `docs/hostinger-secrets.md`; si faltan credenciales reales no se inventan valores (RF-33, RF-34, RF-38).
5. Verificar que `secrets.enc.yaml` permanece sin cambios en este corte y que `scripts/checks/secret-hygiene.sh` sigue en verde (RF-32, RF-43).

### 6. Documentación manual y referencias (RF-35, RF-36, RF-37, RF-38, RF-39, RF-40, RF-27)

1. Crear `docs/email-smtp.md` con:
   - **Cuenta de Brevo:** creación/aprobación de la cuenta, verificación del remitente/dominio `friendly-e-shop.cloud` y consideraciones del plan gratuito (RF-35).
   - **Clave SMTP:** cómo obtener las credenciales SMTP de Brevo (usuario y clave), host `smtp-relay.brevo.com`, puerto `587`, STARTTLS activo y remitente `no-reply@friendly-e-shop.cloud` / `Friendly E-Shop`; qué claves de `app-secrets` (`smtp-username`, `smtp-password`) reciben esos valores (RF-36).
   - **DNS del dominio:** registros SPF, DKIM y DMARC para `friendly-e-shop.cloud` copiando los valores exactos que entrega Brevo, con comandos de verificación (`dig`) y sin inventar valores reales (RF-37).
   - **Actualización SOPS en Hostinger:** editar la copia local real de `secrets.placeholder.yaml`, cifrar con `scripts/secrets/encrypt.sh`, restaurar el placeholder, comprobar que el descifrado no contiene `REPLACE_`, commitear solo `secrets.enc.yaml` y desplegar según `docs/hostinger-secrets.md` (RF-38).
   - **Reinicio de pods:** tras aplicar el secreto, `kubectl -n apps rollout restart deployment/notifications-api` y `rollout status`, verificando sin imprimir valores que las claves existen; referencia al kubeconfig de Hostinger de `docs/hostinger-secrets.md` (RF-39).
   - **Uso local de Mailpit:** host `mailpit.friendly-e-shop.test`, mapeo a `127.0.0.1`, `minikube tunnel`, SMTP interno `mailpit.platform.svc.cluster.local:1025` sin auth y sin salida a Internet; alternativa de verificación con `port-forward` (RF-27, RF-36).
   - **Verificación:** comandos para inspeccionar el `env` del pod, consultar la API/UI de Mailpit y comprobar que no hay credenciales SMTP en claro en el repo (RF-35 a RF-39).
2. Actualizar `docs/secrets.md`: mencionar las claves `smtp-username`/`smtp-password` en el flujo de placeholder y re-cifrado de Hostinger y enlazar a [`email-smtp.md`](email-smtp.md) para el procedimiento manual de Brevo y reinicio de pods (RF-40).
3. No escribir credenciales reales ni valores de DNS reales inventados en la documentación (RF-32).

### 7. Validación y verificación (RF-43 y apoyo a todos los RF)

1. `make verify` (validate + lint + policy + consistency) en verde:
   - `validate` renderiza ambos overlays con `kustomize build` y `kubeconform -strict` (RF-43).
   - `lint` y `secret-hygiene.sh` confirman que no hay secretos en claro fuera de Minikube/placeholder y que `secrets.enc.yaml` sigue cifrado (RF-32, RF-43).
   - `policy` confirma que `notifications-api` y Mailpit cumplen `k8s.rego` en Minikube y que Hostinger cumple `production.rego` sin Mailpit (RF-42, RF-43).
   - `consistency` confirma que los `secretKeyRef` SMTP de la base existen en `secrets.placeholder.yaml` (RF-8, RF-9, RF-30, RF-31, RF-43).
2. Inspeccionar `kustomize build` de Minikube: `notifications-api` tiene `SMTP_HOST=mailpit.platform.svc.cluster.local`, `SMTP_PORT=1025`, `SMTP_STARTTLS=false`, no tiene `SMTP_USERNAME`/`SMTP_PASSWORD`, conserva variables previas; existe Mailpit en `platform` con Service `1025`/`8025`, Ingress `mailpit.friendly-e-shop.test` a `8025` y NetworkPolicy `1025` desde `apps` + `8025` desde `ingress-nginx`; `app-secrets` tiene `smtp-username`/`smtp-password` locales (RF-15 a RF-22, RF-24, RF-25, RF-27, RF-28, RF-29, RF-41, RF-42).
3. Inspeccionar `kustomize build` de Hostinger: `notifications-api` tiene los valores de Brevo y `SMTP_USERNAME`/`SMTP_PASSWORD` por `secretKeyRef` a `app-secrets`; no existe ningún recurso `mailpit` ni Ingress `mailpit.friendly-e-shop.test`; `secrets.placeholder.yaml` declara `smtp-username`/`smtp-password` con `REPLACE_ME`; `secrets.enc.yaml` no cambió (RF-10 a RF-14, RF-23, RF-30 a RF-33, RF-41).
4. Con Minikube disponible: `make deploy`, verificar pod `mailpit` listo en `platform`, UI accesible en `http://mailpit.friendly-e-shop.test` con el mapeo a `/etc/hosts` y `minikube tunnel`, y opcionalmente comprobar SMTP al Service `mailpit.platform.svc.cluster.local:1025` desde un pod de `apps` sin credenciales y con verificación de que el puerto `1025` no responde vía ingress (RF-19 a RF-22, RF-24 a RF-27, RF-42).
5. Comprobar que no se modificaron aplicaciones, Terraform, CI/CD, Ingress de producción ni otros servicios (fuera de alcance); el diff del corte se limita a los archivos previstos.

## Mapa RF → trabajo

| RF | Piezas del plan |
|---|---|
| RF-1 | §1 `SMTP_HOST` en base; §2 override Minikube; §7 render |
| RF-2 | §1 `SMTP_PORT` en base; §2 override Minikube; §7 render |
| RF-3 | §1 `SMTP_USERNAME` en base; §7 render |
| RF-4 | §1 `SMTP_PASSWORD` en base; §7 render |
| RF-5 | §1 `SMTP_FROM` en base; §7 render |
| RF-6 | §1 `SMTP_FROM_NAME` en base; §7 render |
| RF-7 | §1 `SMTP_STARTTLS` en base; §2 override Minikube; §7 render |
| RF-8 | §1 `SMTP_USERNAME` ← `app-secrets/smtp-username`; §5 placeholder; §7 consistency |
| RF-9 | §1 `SMTP_PASSWORD` ← `app-secrets/smtp-password`; §5 placeholder; §7 consistency |
| RF-10 | §1 valor base `smtp-relay.brevo.com` heredado por Hostinger; §7 |
| RF-11 | §1 valor base `587`; §7 |
| RF-12 | §1 valor base `true`; §7 |
| RF-13 | §1 valor base `no-reply@friendly-e-shop.cloud`; §7 |
| RF-14 | §1 valor base `Friendly E-Shop`; §7 |
| RF-15 | §2 parche Minikube `mailpit.platform.svc.cluster.local`; §7 |
| RF-16 | §2 parche Minikube `1025`; §7 |
| RF-17 | §2 parche Minikube `false`; §7 |
| RF-18 | §2 eliminación de `SMTP_USERNAME`/`SMTP_PASSWORD` en Minikube con `$patch: delete`; §7 |
| RF-19 | §3 Deployment/Service Mailpit en `resources/mailpit.yaml` y registro en kustomization Minikube; §7 |
| RF-20 | §3 contenedor/Service Mailpit puerto `1025`; §7 |
| RF-21 | §3 contenedor/Service Mailpit puerto `8025`; §7 |
| RF-22 | §3 Ingress `mailpit` host `mailpit.friendly-e-shop.test` hacia `8025`; §7 |
| RF-23 | §3/§4 ausencia de Mailpit en base y Hostinger; §7 render Hostinger |
| RF-24 | §4 NetworkPolicy `mailpit-ingress` regla `apps` → `1025`; §7 |
| RF-25 | §4 NetworkPolicy `mailpit-ingress` regla `ingress-nginx` → `8025`; §7 |
| RF-26 | §3/§4 Ingress solo a `8025`, sin `ingress-nginx` a `1025`; §7 |
| RF-27 | §3 actualización `scripts/cluster/create.sh`, `README.md` y `docs/email-smtp.md`; §6 |
| RF-28 | §5 `smtp-username` local en `app-secrets` Minikube; §7 |
| RF-29 | §5 `smtp-password` local en `app-secrets` Minikube; §7 |
| RF-30 | §5 `smtp-username: REPLACE_ME` en placeholder Hostinger; §7 consistency |
| RF-31 | §5 `smtp-password: REPLACE_ME` en placeholder Hostinger; §7 consistency |
| RF-32 | §5 sin credenciales reales ni cambios a `secrets.enc.yaml`; §6 sin valores reales; §7 hygiene |
| RF-33 | §5/§6 actualización de `secrets.enc.yaml` como paso manual documentado; §7 sin cambios en enc |
| RF-34 | §5/§6 placeholder conserva `REPLACE_ME` y no se inventan valores; §6 procedimiento SOPS |
| RF-35 | §6 `docs/email-smtp.md` cuenta de Brevo |
| RF-36 | §6 `docs/email-smtp.md` clave SMTP y valores de conexión/remitente |
| RF-37 | §6 `docs/email-smtp.md` SPF/DKIM/DMARC y verificación DNS |
| RF-38 | §6 `docs/email-smtp.md` actualización SOPS y recifrado |
| RF-39 | §6 `docs/email-smtp.md` reinicio de pods de `notifications-api` |
| RF-40 | §6 actualización de `docs/secrets.md` con referencia a `docs/email-smtp.md` |
| RF-41 | §1 base común, §2 solo parche Minikube, §3 sin tocar base/Hostinger; §7 renders |
| RF-42 | §3 `securityContext`, recursos, probes y `readOnlyRootFilesystem` de Mailpit; §7 policy |
| RF-43 | §7 `make verify` (validate, lint, policy, consistency) y verificaciones de render |
| Todos (validación) | §7 `make verify` y comprobación operativa en Minikube si está disponible |

## Criterios de verificación

- El render de Minikube muestra en `notifications-api` `SMTP_HOST=mailpit.platform.svc.cluster.local`, `SMTP_PORT=1025`, `SMTP_STARTTLS=false`, sin `SMTP_USERNAME`/`SMTP_PASSWORD`, conservando `SMTP_FROM`, `SMTP_FROM_NAME` y las variables previas.
- El render de Hostinger muestra en `notifications-api` `SMTP_HOST=smtp-relay.brevo.com`, `SMTP_PORT=587`, `SMTP_STARTTLS=true`, `SMTP_FROM=no-reply@friendly-e-shop.cloud`, `SMTP_FROM_NAME=Friendly E-Shop`, y `SMTP_USERNAME`/`SMTP_PASSWORD` por `secretKeyRef` a `app-secrets` (`smtp-username`, `smtp-password`).
- El render de Minikube contiene Mailpit en namespace `platform` con Service `smtp/1025` y `http/8025`, Ingress `mailpit.friendly-e-shop.test` hacia `8025`, y NetworkPolicy `apps` → `1025` + `ingress-nginx` → `8025`; Mailpit cumple `policy/k8s.rego`.
- El render de Hostinger no contiene Deployment, Service, Ingress ni NetworkPolicy de Mailpit.
- `app-secrets` de Minikube contiene `smtp-username`/`smtp-password` con valores locales; el placeholder de Hostinger contiene ambas claves con `REPLACE_ME`; `secrets.enc.yaml` no cambia.
- `docs/email-smtp.md` cubre cuenta Brevo, clave SMTP, SPF/DKIM/DMARC, actualización SOPS y reinicio de pods; `docs/secrets.md` lo referencia; `scripts/cluster/create.sh` y `README.md` indican el mapeo de `mailpit.friendly-e-shop.test` a `127.0.0.1`.
- `make verify` termina en verde y `scripts/checks/secret-hygiene.sh` no detecta material sensible en claro; no hay cambios en aplicaciones, Terraform ni CI/CD.

## Notas

- La spec no tiene dudas abiertas; este plan no introduce decisiones de producto nuevas más allá de la implementación concreta (valores locales, imagen fijada de Mailpit y política de red en el overlay local).
- `secrets.enc.yaml` queda deliberadamente sin tocar en este corte: el operador completa las claves SMTP reales y re-cifra según `docs/email-smtp.md` y `docs/hostinger-secrets.md`.
- Mailpit es efímero y solo local; no se persisten correos ni se despliega en Hostinger.
- Las variables SMTP comunes y los valores de Brevo viven en la base; Minikube solo parchea lo específico de su entorno, manteniendo la estructura base/overlay sin duplicar manifiestos.
