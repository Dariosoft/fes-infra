# Plan 009 — Conexión asíncrona de account-api con notifications-api para correos de cuenta

## Resumen

Entregar a `account-api` las variables RabbitMQ existentes en la definición base compartida por Minikube y Hostinger (`RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local`, `RABBITMQ_USERNAME=app` y `RABBITMQ_PASSWORD` desde `app-secrets`/`rabbitmq-password`), sin agregar `NOTIFICATIONS_API_BASE_URL` ni crear secretos nuevos. Extender la topología RabbitMQ base de `kubernetes/base/platform/rabbitmq-topology.yaml` con el exchange durable `accounts` (topic), la cola durable `account.email` enlazada con routing key `account.email` y dead-letter a `account.email.retry`, la cola durable `account.email.retry` con TTL de 30 s que devuelve a `account.email` y la cola durable `account.email.dlq` con retención de 14 días, conservando intacta la topología existente. Hacer que `account-api` espere a que el Job `rabbitmq-topology` exista y complete antes de arrancar su contenedor principal mediante el ServiceAccount `rabbitmq-topology-waiter`, `automountServiceAccountToken: true` y el mismo patrón de `initContainers` de las otras APIs. No se tocan `notifications-api`, `panel-api`, los secretos, las políticas de red, la topología pública, Terraform ni CI/CD; el gate de calidad es `make verify`.

## Decisiones de diseño

- **Sin dependencia HTTP para correos de cuenta.** Se elimina la necesidad de `NOTIFICATIONS_API_BASE_URL` en `account-api`. El envío es asíncrono con RabbitMQ y outbox transaccional en la aplicación; la infraestructura solo entrega la conexión y la topología. `panel-api` conserva su propia variable `NOTIFICATIONS_API_BASE_URL` sin cambios.
- **Variables RabbitMQ en la base.** `kubernetes/base/account-api/deployment.yaml` declara las tres variables RabbitMQ reutilizando `app-secrets`/`rabbitmq-password`. Minikube y Hostinger heredan la base sin duplicar manifiestos ni agregar variables en sus parches de entorno.
- **Topología en la base común.** `kubernetes/base/platform/rabbitmq-topology.yaml` concentra la declaración idempotente del exchange y las colas nuevas junto a `orders`, `stock` y `payments`. Ambos overlays heredan el `ConfigMap` y el `Job` existentes, sin cambios en el patrón idempotente ni en el `Job`.
- **Reintento y agotados con el exchange por defecto.** Igual que la topología vigente, la cola principal usa `x-dead-letter-exchange: ""` y `x-dead-letter-routing-key: account.email.retry`; la cola de reintento usa `x-message-ttl: 30000` con DLX `""` y routing key `account.email`; la cola de agotados usa `x-message-ttl: 1209600000` (14 días). El conteo de intentos y la publicación a la DLQ son responsabilidad de los consumidores y quedan fuera de este corte.
- **Espera reutilizando el ServiceAccount existente.** `account-api` usa `serviceAccountName: rabbitmq-topology-waiter` y `automountServiceAccountToken: true`, con dos `initContainers` que esperan la creación y finalización de `job/rabbitmq-topology` en `platform`. El ServiceAccount, `Role` y `RoleBinding` ya existen en `kubernetes/base/rabbitmq-topology-rbac.yaml` y no se modifican.
- **Sin cambios de red ni secretos.** La NetworkPolicy `platform-ingress` ya permite TCP `5672` desde `apps` y `platform`; `notifications-api` vive en `apps` y `account-api` también, de modo que no se requieren puertos, políticas ni secretos nuevos. `app-secrets` ya contiene `rabbitmq-password` en Minikube y en el placeholder de Hostinger.
- **Sin cambios de despliegue.** `scripts/deploy/deploy.sh` ya recrea y espera `job/rabbitmq-topology` antes de aplicar el overlay de Minikube, y `scripts/deploy/hostinger-deploy.sh` ya espera los Jobs de topología antes de reanudar las aplicaciones. Los `initContainers` de `account-api` cubren además un `kubectl apply` manual y los reinicios posteriores.

## Estado de partida

- `kubernetes/base/account-api/deployment.yaml` declara `automountServiceAccountToken: false`, no tiene `serviceAccountName` ni `initContainers`, y su `env` contiene `DATABASE_*`, `GOOGLE_*`, `S3_*`, `OTEL_RESOURCE_ATTRIBUTES` y `JAVA_TOOL_OPTIONS`. No tiene variables `RABBITMQ_*` ni `NOTIFICATIONS_API_BASE_URL`.
- `kubernetes/base/notifications-api/deployment.yaml` ya tiene `serviceAccountName: rabbitmq-topology-waiter`, `automountServiceAccountToken: true`, `initContainers` de espera de RabbitMQ/Kafka, variables `RABBITMQ_*` y la configuración `SMTP_*` de la spec 008. No requiere cambios en este corte.
- `kubernetes/base/order-api/deployment.yaml` y `kubernetes/base/catalog-api/deployment.yaml` ya reciben variables `RABBITMQ_*` y esperan `job/rabbitmq-topology` con `rabbitmq-topology-waiter`; son el patrón de referencia para `account-api`.
- `kubernetes/base/platform/rabbitmq-topology.yaml` declara los exchanges `orders`, `stock` y `payments`, las colas de venta, stock y pagos, y sus enlaces. No declara `accounts`, `account.email`, `account.email.retry` ni `account.email.dlq`.
- `kubernetes/base/platform/rabbitmq.yaml` define el RabbitMQ existente (usuario `app`, vhost `friendly`, AMQP `5672`) y `kubernetes/base/platform/network-policies.yaml` permite `5672` desde `apps` y `platform`. No se tocan.
- `kubernetes/base/rabbitmq-topology-rbac.yaml` ya crea el ServiceAccount `rabbitmq-topology-waiter` en `apps` y el `Role`/`RoleBinding` de lectura de Jobs en `platform`. No se requieren permisos nuevos.
- `kubernetes/overlays/minikube/patches/account-api/env-patch.yaml` y `kubernetes/overlays/hostinger/account-api-env-patch.yaml` agregan `SESSION_COOKIE_*`, `BROWSER_ORIGINS` y `PUBLIC_API_BASE_URL`; ambos overlays heredan `../../base`. No hay variables RabbitMQ en los parches y no hace falta agregarlas.
- `kubernetes/overlays/minikube/resources/secrets.yaml` (`app-secrets`) y `kubernetes/overlays/hostinger/secrets.placeholder.yaml` (`app-secrets`) ya incluyen `rabbitmq-password`; `secrets.enc.yaml` está cifrado y no se modifica.
- `scripts/checks/consistency.py` exige que cada `secretKeyRef` de la base exista en el placeholder de Hostinger; `app-secrets/rabbitmq-password` ya existe, por lo que `make consistency` debe seguir en verde sin cambios de secretos.
- `policy/k8s.rego` y `policy/production.rego` exigen límites, requests, `readinessProbe`, `runAsNonRoot` y postura de producción; `account-api` ya cumple y debe conservar su postura al agregar los `initContainers`.
- `docs/email-smtp.md` y la spec 008 ya cubren la configuración SMTP existente de `notifications-api`; no se modifica documentación en este corte.

## Alcance y límites

**En alcance (repositorio `infra`):**

- Variables RabbitMQ de `account-api` en `kubernetes/base/account-api/deployment.yaml`, con contraseña desde `app-secrets`/`rabbitmq-password`.
- ServiceAccount `rabbitmq-topology-waiter`, montaje de token e `initContainers` de espera del Job `rabbitmq-topology` en `account-api`.
- Extensión idempotente de `kubernetes/base/platform/rabbitmq-topology.yaml` con el exchange `accounts`, las colas `account.email`, `account.email.retry`, `account.email.dlq` y el binding `accounts`/`account.email`.
- Verificación de paridad base/overlay, conservación de servicios, secretos, red y postura, y `make verify` como gate.
- Verificación operativa en Minikube si el clúster está disponible.

**Fuera de alcance (respeta la spec):**

- Implementar en `account-api` el outbox transaccional, su relay, el productor RabbitMQ, el conteo de intentos o la publicación a la DLQ.
- Implementar en `notifications-api` el consumidor de `account.email`, plantillas, envío SMTP, reintentos o publicación a la DLQ.
- Agregar `NOTIFICATIONS_API_BASE_URL` a `account-api` o una llamada HTTP entre servicios para correos de cuenta.
- Crear secretos nuevos, modificar `app-secrets`, `platform-secrets`, `secrets.enc.yaml`, `SMTP_*`, `BROWSER_ORIGINS` o `panel-api`.
- Cambiar RabbitMQ, su usuario, vhost, PVC, sondas, imagen o la topología existente; abrir puertos o políticas de red.
- Cambiar topología pública, Ingress, DNS, certificados, Terraform, pipelines de CI/CD o documentación en `docs/`.
- Modificar el código de las aplicaciones.

## Skills y convenciones a respetar

- **k8s-manifest-generator / base+overlay:** las variables RabbitMQ comunes, el ServiceAccount y los `initContainers` de `account-api` viven en `kubernetes/base/account-api/deployment.yaml`; Minikube y Hostinger heredan sin duplicar manifiestos. La topología nueva se agrega a la base de plataforma común. Se conservan probes, límites, `readOnlyRootFilesystem`, `runAsNonRoot`, `seccompProfile` y `capabilities.drop`.
- **k8s-custom-good-practices:** no hay cambios en `Makefile` ni en scripts; los parches de Minikube existentes siguen en `kubernetes/overlays/minikube/patches/account-api/`. No se inventan carpetas nuevas ni se duplican recursos entre overlays.
- **secrets-management / `docs/secrets.md`:** no se agregan claves ni valores; se reutiliza `app-secrets`/`rabbitmq-password` que ya existe en Minikube, en el placeholder de Hostinger y cifrado en `secrets.enc.yaml`. No se versionan credenciales en claro y `secret-hygiene.sh` debe seguir en verde.
- **deployment-pipeline-design / `docs/ci-cd.md`:** no hay cambios de pipeline. `scripts/deploy/deploy.sh` y `scripts/deploy/hostinger-deploy.sh` ya esperan la topología antes de las aplicaciones; el gate de calidad sigue siendo `make verify`.
- **Políticas (`policy/`):** no se modifica `policy/`; `account-api` debe seguir cumpliendo `k8s.rego` en ambos overlays y `production.rego` en Hostinger.
- **Terraform:** sin cambios; no aplican reglas de módulos ni estilo Terraform nuevos.

## Desglose técnico por RF

### 1. Variables RabbitMQ de `account-api` en la base (RF-1, RF-2, RF-3, RF-4, RF-5, RF-6, RF-7, RF-8, RF-9)

1. En `kubernetes/base/account-api/deployment.yaml`, en el contenedor `account-api`, agregar a `env` sin reescribir las existentes:
   - `RABBITMQ_HOST` con `value: rabbitmq.platform.svc.cluster.local` (RF-2).
   - `RABBITMQ_USERNAME` con `value: app` (RF-3).
   - `RABBITMQ_PASSWORD` con `valueFrom.secretKeyRef: {name: app-secrets, key: rabbitmq-password}` (RF-4, RF-9).
2. No agregar `NOTIFICATIONS_API_BASE_URL` a `account-api` ni una referencia HTTP a `notifications-api` (RF-1).
3. Conservar intactas `DATABASE_URL`, `DATABASE_USERNAME`, `DATABASE_PASSWORD`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `S3_ENDPOINT`, `S3_BUCKET`, `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`, probes, recursos, `securityContext` y volúmenes (RF-8, RF-23).
4. No modificar `kubernetes/overlays/minikube/patches/account-api/env-patch.yaml` ni `kubernetes/overlays/hostinger/account-api-env-patch.yaml`: ambos heredan las variables de la base y conservan `SESSION_COOKIE_*`, `BROWSER_ORIGINS` y `PUBLIC_API_BASE_URL` (RF-5, RF-6, RF-7, RF-26).
5. No modificar `kubernetes/overlays/minikube/resources/secrets.yaml`, `kubernetes/overlays/hostinger/secrets.placeholder.yaml` ni `secrets.enc.yaml`; la clave `rabbitmq-password` ya existe y no se crean secretos nuevos (RF-9).

### 2. Espera del Job `rabbitmq-topology` y postura de `account-api` (RF-18, RF-19, RF-20, RF-21, RF-22, RF-23)

1. En `kubernetes/base/account-api/deployment.yaml`, en `spec.template.spec`:
   - Agregar `serviceAccountName: rabbitmq-topology-waiter` (RF-20).
   - Cambiar `automountServiceAccountToken: false` a `automountServiceAccountToken: true` para permitir la espera con `kubectl` (RF-21).
   - Agregar dos `initContainers` con el mismo patrón que `order-api`, `catalog-api` y `notifications-api`:
     - `wait-for-rabbitmq-topology-job`: imagen `registry.k8s.io/kubectl:v1.37.1`, comando `kubectl wait --for=create --timeout=300s -n platform job/rabbitmq-topology` (RF-18).
     - `wait-for-rabbitmq-topology`: misma imagen, comando `kubectl wait --for=condition=complete --timeout=600s -n platform job/rabbitmq-topology` (RF-19).
   - Aplicar a ambos `initContainers` los mismos `resources` (`requests: cpu 10m/memory 32Mi`, `limits: cpu 100m/memory 64Mi`) y `securityContext` (`allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: true`, `runAsNonRoot: true`, `runAsUser: 10001`) que usan las demás APIs (RF-23).
2. No modificar `kubernetes/base/rabbitmq-topology-rbac.yaml`: el ServiceAccount, el `Role` de `get/list/watch` sobre Jobs en `platform` y el `RoleBinding` ya existen y cubren a `account-api` (RF-20, RF-22).
3. Conservar en `account-api` el `securityContext` del pod y del contenedor, `readinessProbe`, `livenessProbe`, `startupProbe`, `resources` y el volumen `tmp` (RF-23).
4. Verificar que los parches de Minikube (`env-patch.yaml`, `debug.yaml`, `live.yaml`) y Hostinger (`account-api-env-patch.yaml`, `image-pull-secrets-patch.yaml`, `rollout-strategy-patch.yaml`) se fusionan sin eliminar `serviceAccountName`, `automountServiceAccountToken` ni los `initContainers` (RF-18 a RF-23).

### 3. Topología RabbitMQ `accounts`/`account.email` en la base (RF-10, RF-11, RF-12, RF-13, RF-14, RF-15, RF-16, RF-17)

1. En `kubernetes/base/platform/rabbitmq-topology.yaml`, en el script `topology.py` del `ConfigMap`:
   - Agregar `("accounts", "topic")` a `EXCHANGES`; el bucle existente ya declara `durable=True` (RF-10).
   - Agregar a `QUEUES`:
     - `account.email` con `{"x-dead-letter-exchange": DEFAULT_EXCHANGE, "x-dead-letter-routing-key": "account.email.retry"}` (RF-11, RF-13).
     - `account.email.retry` con `{"x-message-ttl": 30000, "x-dead-letter-exchange": DEFAULT_EXCHANGE, "x-dead-letter-routing-key": "account.email"}` (RF-14).
     - `account.email.dlq` con `{"x-message-ttl": 1209600000}` (RF-15).
   - Agregar a `BINDINGS`: `("account.email", "accounts", "account.email")` (RF-12).
2. No cambiar las entradas existentes de `EXCHANGES`, `QUEUES` y `BINDINGS` (`orders`, `stock`, `payments`, `seller.notify`, `order.stock-results`, `payment.process`, `stock.release` y sus colas de reintento/DLQ) (RF-17).
3. Conservar el patrón idempotente del script y el `Job` `rabbitmq-topology` sin cambios de imagen, variables, postura ni `ttlSecondsAfterFinished`, de modo que el `Job` permanezca `Completed` para los `initContainers` (RF-16, RF-17).
4. No duplicar la definición en `kubernetes/overlays/minikube` ni `kubernetes/overlays/hostinger`: ambos heredan `kubernetes/base/platform` (RF-10, RF-16).

### 4. Conservación de servicios, secretos, conectividad y límites (RF-1, RF-9, RF-24, RF-25, RF-26, RF-27, RF-28, RF-29, RF-30, RF-31)

1. No modificar `kubernetes/base/notifications-api/deployment.yaml` ni `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml`: se conservan `RABBITMQ_*`, `SMTP_*`, `initContainers` y el resto de su configuración (RF-24, RF-25).
2. No modificar `BROWSER_ORIGINS` de `account-api` en los parches de Minikube y Hostinger (RF-26).
3. No modificar `kubernetes/base/panel-api/deployment.yaml`, los parches de `panel-api` ni el valor existente `NOTIFICATIONS_API_BASE_URL`; tampoco el resto de servicios de `apps` (RF-27).
4. No modificar `kubernetes/base/platform/rabbitmq.yaml`, `kubernetes/base/platform/network-policies.yaml`, `kubernetes/overlays/minikube/resources/network-policies.yaml` ni `kubernetes/overlays/hostinger/network-policy.yaml`: la regla existente `platform-ingress` ya permite TCP `5672` desde `apps` y `platform`, y `notifications-api` está en `apps` (RF-28).
5. No modificar Ingress, recursos públicos, DNS, certificados, Terraform ni `.github/` o pipelines (RF-29, RF-30).
6. No crear documentos nuevos en `docs/` ni modificar los existentes; la entrega se limita a manifiestos de `kubernetes/base` y a la documentación de la spec (RF-31).
7. Confirmar que `scripts/deploy/deploy.sh` y `scripts/deploy/hostinger-deploy.sh` ya esperan `job/rabbitmq-topology` antes de las aplicaciones, por lo que no requieren cambios (RF-32).

### 5. Validación y verificación (RF-32, RF-33 y apoyo a todos los RF)

1. Ejecutar `make verify` (validate + lint + policy + consistency) en verde (RF-33):
   - `validate` renderiza ambos overlays con `kustomize build` y valida con `kubeconform -strict`.
   - `lint` y `secret-hygiene.sh` confirman que no hay secretos nuevos ni material sensible en claro.
   - `policy` confirma que `account-api` y ambos overlays cumplen `policy/k8s.rego` y `policy/production.rego`.
   - `consistency` confirma que el nuevo `secretKeyRef` `app-secrets`/`rabbitmq-password` existe en el placeholder de Hostinger.
2. Inspeccionar `kustomize build kubernetes/overlays/minikube` y `kustomize build kubernetes/overlays/hostinger`:
   - `account-api` tiene `RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local`, `RABBITMQ_USERNAME=app`, `RABBITMQ_PASSWORD` por `secretKeyRef` a `app-secrets`/`rabbitmq-password`, no tiene `NOTIFICATIONS_API_BASE_URL` y conserva sus variables previas (RF-1, RF-2, RF-3, RF-4, RF-5, RF-6, RF-7, RF-8).
   - `account-api` tiene `serviceAccountName: rabbitmq-topology-waiter`, `automountServiceAccountToken: true` y los dos `initContainers` de espera, conservando su postura (RF-18, RF-19, RF-20, RF-21, RF-23).
   - El `ConfigMap`/`Job` de topología aparecen una sola vez y el script declara `accounts`, `account.email`, `account.email.retry`, `account.email.dlq` con los argumentos y binding acordados, junto a los recursos existentes sin cambios (RF-10 a RF-17).
   - `notifications-api`, `panel-api`, `BROWSER_ORIGINS`, secretos y NetworkPolicies permanecen sin cambios (RF-9, RF-24 a RF-28).
3. Verificar que el diff del corte no incluye Ingress, DNS, certificados, Terraform, CI/CD ni `docs/` (RF-29, RF-30, RF-31).
4. Con Minikube disponible: `make deploy`, confirmar que `job/rabbitmq-topology` queda `Completed`, que las colas nuevas existen con sus argumentos y binding, que `account-api` queda en `Init` si la topología todavía no está lista y arranca después, y que reaplicar el Job no duplica recursos ni produce `PRECONDITION_FAILED` (RF-16, RF-18, RF-19, RF-32). Si el clúster no está disponible, dejar constancia y diferir solo esta verificación operativa.

## Mapa RF → trabajo

| RF | Piezas del plan |
|---|---|
| RF-1 | §1 no agregar `NOTIFICATIONS_API_BASE_URL` a `account-api`; §5 render |
| RF-2 | §1 `RABBITMQ_HOST` en base; §5 render |
| RF-3 | §1 `RABBITMQ_USERNAME` en base; §5 render |
| RF-4 | §1 `RABBITMQ_PASSWORD` ← `app-secrets`/`rabbitmq-password`; §5 consistency |
| RF-5 | §1 definición común en base; §5 renders de ambos overlays |
| RF-6 | §1 herencia de Minikube y conservación de su parche; §5 render Minikube |
| RF-7 | §1 herencia de Hostinger y conservación de su parche; §5 render Hostinger |
| RF-8 | §1 conservación de `env` existentes; §5 render |
| RF-9 | §1 sin tocar secretos; §4 sin cambios de secretos; §5 lint/consistency |
| RF-10 | §3 exchange `accounts` en `EXCHANGES`; §5 render |
| RF-11 | §3 cola `account.email` en `QUEUES`; §5 render |
| RF-12 | §3 binding `account.email` ← `accounts`/`account.email`; §5 render |
| RF-13 | §3 DLX de `account.email` a `account.email.retry`; §5 render |
| RF-14 | §3 `account.email.retry` TTL `30000` y DLX a `account.email`; §5 render |
| RF-15 | §3 `account.email.dlq` TTL `1209600000`; §5 render |
| RF-16 | §3 declaración idempotente y Job sin cambios; §5 verificación de reaplicación |
| RF-17 | §3 conservación de `EXCHANGES`/`QUEUES`/`BINDINGS` existentes; §5 render |
| RF-18 | §2 initContainer `wait-for-rabbitmq-topology-job`; §5 render |
| RF-19 | §2 initContainer `wait-for-rabbitmq-topology`; §5 render |
| RF-20 | §2 `serviceAccountName: rabbitmq-topology-waiter` y patrón de initContainers; §5 render |
| RF-21 | §2 `automountServiceAccountToken: true`; §5 render |
| RF-22 | §2 sin cambios en `rabbitmq-topology-rbac.yaml`; §5 render/diff |
| RF-23 | §2 conservación de postura de `account-api`; §5 policy/render |
| RF-24 | §4 sin cambios en `notifications-api`; §5 render |
| RF-25 | §4 sin cambios en `SMTP_*`; §5 render |
| RF-26 | §4 sin cambios en `BROWSER_ORIGINS`; §5 render |
| RF-27 | §4 sin cambios en `panel-api` y otros servicios; §5 render |
| RF-28 | §4 reutilización de `platform-ingress` y TCP `5672`; §5 diff de red |
| RF-29 | §4 sin cambios públicos/Terraform; §5 diff |
| RF-30 | §4 sin cambios de CI/CD; §5 diff |
| RF-31 | §4 sin documentación nueva en `docs/`; §5 diff |
| RF-32 | §4 scripts de despliegue ya esperan el Job; §5 verificación operativa |
| RF-33 | §5 `make verify` completo |

## Criterios de verificación

- El render de Minikube y el de Hostinger muestran `account-api` con `RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local`, `RABBITMQ_USERNAME=app`, `RABBITMQ_PASSWORD` por `secretKeyRef` a `app-secrets`/`rabbitmq-password`, sin `NOTIFICATIONS_API_BASE_URL`, conservando DB, Google, S3, `BROWSER_ORIGINS`, sesión, URL pública, telemetría y JVM.
- El render de ambos entornos muestra `account-api` con `serviceAccountName: rabbitmq-topology-waiter`, `automountServiceAccountToken: true` y dos `initContainers` de espera del Job `rabbitmq-topology`, conservando securityContext, probes y recursos.
- El render de ambos entornos contiene el exchange durable `accounts` (topic), las colas durables `account.email`, `account.email.retry` y `account.email.dlq` con sus argumentos y el binding `accounts`/`account.email`, y conserva sin cambios la topología previa.
- `kubernetes/base/rabbitmq-topology-rbac.yaml`, `kubernetes/base/platform/network-policies.yaml`, los overlays de red, `notifications-api`, `panel-api`, los secretos y `docs/` no cambian.
- No se agregan secretos ni material sensible en claro; `scripts/checks/secret-hygiene.sh` y `make consistency` siguen en verde.
- `make verify` termina en verde y, con Minikube disponible, el Job completa, las colas existen y `account-api` espera la topología antes de arrancar.

## Notas

- La spec no tiene dudas abiertas; este plan no introduce decisiones de producto nuevas.
- El outbox transaccional y el productor en `account-api`, así como el consumidor en `notifications-api`, son responsabilidad de sus repositorios y quedan fuera de este corte; la infraestructura solo garantiza la conexión, la topología y el orden de arranque.
- No se actualizan `docs/stack.md` ni `docs/architecture.md` porque la spec limita este corte a la configuración y a la documentación de la spec; cualquier actualización documental de la topología nueva corresponde a otro corte.
- Se reutiliza el ServiceAccount y el RBAC existentes de `rabbitmq-topology-waiter`; no se crean permisos, secretos, puertos ni políticas de red.
