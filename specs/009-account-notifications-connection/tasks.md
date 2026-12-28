# Tareas 009 — Conexión asíncrona de account-api con notifications-api para correos de cuenta

Ordenadas por dependencia. Cada tarea ~20–30 min. Solo toca `infra`; no implementa outbox, productores, consumidores, código de aplicaciones, Terraform, CI/CD ni documentación en `docs/`. Gate final: `make verify`.

## Relevamiento y base de `account-api`

- [x] **T1. Relevar y confirmar la reutilización de ServiceAccount, RBAC, secretos y conectividad**
  - Cubierta: RF-1, RF-5, RF-6, RF-7, RF-9, RF-20, RF-21, RF-22, RF-27, RF-28
  - Revisar `kubernetes/base/account-api/deployment.yaml`, `kubernetes/base/rabbitmq-topology-rbac.yaml`, `kubernetes/base/platform/network-policies.yaml`, los overlays de `account-api`, `app-secrets` de Minikube y el placeholder de Hostinger. Confirmar que `rabbitmq-topology-waiter` ya existe con Role/RoleBinding de lectura de Jobs en `platform`, que `app-secrets` ya tiene `rabbitmq-password`, que `platform-ingress` ya permite TCP `5672` desde `apps` y `platform`, que `account-api` no usa `NOTIFICATIONS_API_BASE_URL` y que los scripts de despliegue ya esperan `job/rabbitmq-topology`.
  - Done when: quedan anotados los nombres y restricciones exactas, y se confirma que este corte no requiere crear secretos, RBAC, puertos, políticas de red ni cambios en los scripts de despliegue.

- [x] **T2. Declarar las variables RabbitMQ de `account-api` en la base**
  - Cubierta: RF-1, RF-2, RF-3, RF-4, RF-5, RF-6, RF-7, RF-8, RF-9
  - En `kubernetes/base/account-api/deployment.yaml`, contenedor `account-api`, agregar a `env` sin reescribir las existentes: `RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local`, `RABBITMQ_USERNAME=app` y `RABBITMQ_PASSWORD` por `secretKeyRef` a `app-secrets`/`rabbitmq-password`. No agregar `NOTIFICATIONS_API_BASE_URL` ni una referencia HTTP a `notifications-api`; no modificar secretos ni los parches de entorno de `account-api`.
  - Done when: `kustomize build kubernetes/overlays/minikube` y `kustomize build kubernetes/overlays/hostinger` muestran las tres variables RabbitMQ en `account-api`, no muestran `NOTIFICATIONS_API_BASE_URL` en `account-api`, conservan `DATABASE_*`, `GOOGLE_*`, `S3_*`, `BROWSER_ORIGINS`, sesión, URL pública, telemetría y `JAVA_TOOL_OPTIONS`, y la referencia `app-secrets`/`rabbitmq-password` existe en el placeholder de Hostinger.

- [x] **T3. Añadir el ServiceAccount y los `initContainers` de espera a `account-api`**
  - Cubierta: RF-18, RF-19, RF-20, RF-21, RF-22, RF-23
  - En `kubernetes/base/account-api/deployment.yaml`, en `spec.template.spec`, agregar `serviceAccountName: rabbitmq-topology-waiter`, cambiar `automountServiceAccountToken: false` por `true` y agregar los dos `initContainers` con el patrón de `order-api`, `catalog-api` y `notifications-api`: imagen `registry.k8s.io/kubectl:v1.37.1`, `wait-for-rabbitmq-topology-job` con `--for=create --timeout=300s -n platform job/rabbitmq-topology` y `wait-for-rabbitmq-topology` con `--for=condition=complete --timeout=600s -n platform job/rabbitmq-topology`. Aplicar a ambos `initContainers` los mismos `resources` y `securityContext` que las otras APIs y conservar intactos los probes, recursos, `securityContext` y volúmenes del contenedor principal. No modificar `kubernetes/base/rabbitmq-topology-rbac.yaml`.
  - Done when: ambos renders muestran `serviceAccountName: rabbitmq-topology-waiter`, `automountServiceAccountToken: true` y los dos `initContainers` con sus comandos y postura, el contenedor principal conserva su configuración y `rabbitmq-topology-rbac.yaml` sigue sin cambios.

- [x] **T4. Extender la topología RabbitMQ base con el exchange `accounts`**
  - Cubierta: RF-10, RF-16, RF-17
  - En `kubernetes/base/platform/rabbitmq-topology.yaml`, en el script `topology.py` del `ConfigMap`, agregar `("accounts", "topic")` a `EXCHANGES`. Mantener sin cambios las entradas existentes (`orders`, `stock`, `payments`), el patrón idempotente y el `Job` `rabbitmq-topology`.
  - Done when: `kustomize build` de ambos overlays muestra un único `ConfigMap` y un único `Job` de topología, el script declara `accounts` como topic durable y las entradas existentes permanecen idénticas.

- [x] **T5. Añadir las colas `account.email`, `account.email.retry`, `account.email.dlq` y su binding**
  - Cubierta: RF-11, RF-12, RF-13, RF-14, RF-15, RF-16, RF-17
  - En `kubernetes/base/platform/rabbitmq-topology.yaml`, en `topology.py`, agregar a `QUEUES`: `account.email` con `x-dead-letter-exchange: ""` y `x-dead-letter-routing-key: account.email.retry`; `account.email.retry` con `x-message-ttl: 30000`, `x-dead-letter-exchange: ""` y `x-dead-letter-routing-key: account.email`; `account.email.dlq` con `x-message-ttl: 1209600000`. Agregar a `BINDINGS`: `("account.email", "accounts", "account.email")`. Conservar sin cambios el resto de `QUEUES`, `BINDINGS` y el `Job`.
  - Done when: el render de ambos overlays muestra las tres colas con sus argumentos exactos y el binding `account.email` ← `accounts`/`account.email`, conserva las colas y enlaces existentes y una segunda aplicación del script no duplica recursos ni produce `PRECONDITION_FAILED`.

## Conservación y salvaguardas

- [x] **T6. Verificar paridad base/overlay y conservación de servicios y secretos**
  - Cubierta: RF-5, RF-6, RF-7, RF-8, RF-9, RF-24, RF-25, RF-26, RF-27
  - Comparar los renders de Minikube y Hostinger y revisar los diffs de `notifications-api`, `panel-api`, `BROWSER_ORIGINS`, `SMTP_*`, `NOTIFICATIONS_API_BASE_URL` de `panel-api`, fabricantes de secretos (`app-secrets`, `platform-secrets`, `secrets.enc.yaml`) y el resto de los servicios. Confirmar que las variables RabbitMQ y la topología nueva se heredan de la base sin duplicar manifiestos en los overlays.
  - Done when: ambos renders muestran la misma configuración RabbitMQ y topología nuevos, `notifications-api`, `panel-api`, `BROWSER_ORIGINS` y `SMTP_*` quedan intactos, y no hay cambios en archivos de secretos.

- [x] **T7. Verificar la conectividad existente y la ausencia de cambios de red**
  - Cubierta: RF-28
  - Revisar `kubernetes/base/platform/network-policies.yaml`, `kubernetes/overlays/minikube/resources/network-policies.yaml` y `kubernetes/overlays/hostinger/network-policy.yaml`. Confirmar que `platform-ingress` ya permite TCP `5672` desde `apps` y `platform`, que `account-api` y `notifications-api` están en `apps` y que no se abre `15672` ni se crean puertos o políticas nuevas.
  - Done when: el diff no contiene cambios en políticas de red y las reglas existentes son suficientes para la conexión RabbitMQ de `account-api` y `notifications-api`.

- [x] **T8. Ejecutar `make verify` e inspeccionar los renders de ambos entornos**
  - Cubierta: RF-9, RF-10, RF-11, RF-12, RF-13, RF-14, RF-15, RF-16, RF-17, RF-18, RF-19, RF-20, RF-21, RF-22, RF-23, RF-32, RF-33 (apoyo a todos los RF)
  - Ejecutar `make verify` (validate + lint + policy + consistency). Revisar `kustomize build` de Minikube y Hostinger: `account-api` con las tres variables RabbitMQ, sin `NOTIFICATIONS_API_BASE_URL`, con `rabbitmq-topology-waiter`, token habilitado y dos `initContainers`; topología con `accounts`, `account.email`, `account.email.retry`, `account.email.dlq` y binding; `notifications-api`, `panel-api`, secretos y red sin cambios.
  - Done when: `make verify` termina en verde, `secret-hygiene.sh` no reporta material sensible y los renders de ambos entornos cumplen los criterios anteriores.

- [ ] **T9. Verificación operativa en Minikube (si está disponible)**
  - Cubierta: RF-10, RF-11, RF-12, RF-13, RF-14, RF-15, RF-16, RF-17, RF-18, RF-19, RF-28, RF-32
  - Con Minikube activo: `make deploy`, confirmar que `job/rabbitmq-topology` queda `Completed`, que existen el exchange `accounts` y las colas `account.email`, `account.email.retry` y `account.email.dlq` con sus argumentos y binding, y que `account-api` permanece en `Init` si la topología aún no está lista y arranca después. Opcionalmente publicar un mensaje de prueba en `accounts`/`account.email` y comprobar su llegada a `account.email`, su paso por `account.email.retry` y su retención en `account.email.dlq`; reaplicar el Job y confirmar que no duplica recursos. No se espera envío de correo porque el outbox y el consumidor están fuera de alcance.
  - Done when: el Job completa, la topología existe con los argumentos esperados, `account-api` espera la topología antes de arrancar y la reaplicación no duplica recursos, o la verificación operativa queda explícitamente diferida si no hay clúster disponible.

- [x] **T10. Verificar los límites de alcance y cerrar**
  - Cubierta: RF-1, RF-9, RF-24, RF-25, RF-26, RF-27, RF-29, RF-30, RF-31
  - Revisar `git status` y `git diff` para confirmar que solo cambiaron los manifiestos previstos de `kubernetes/base` y la documentación de la spec; que no hay cambios en Ingress, DNS, certificados, Terraform, `.github/`, CI/CD, `docs/`, código de aplicaciones ni secretos; y que no se agregó `NOTIFICATIONS_API_BASE_URL` a `account-api`.
  - Done when: el diff se limita a los archivos permitidos, no hay secretos nuevos ni material sensible y la configuración de los demás servicios permanece intacta.

## Mapa RF → tareas

| RF | Tareas |
|---|---|
| RF-1 | T1, T2, T10 |
| RF-2 | T2, T8 |
| RF-3 | T2, T8 |
| RF-4 | T2, T8 |
| RF-5 | T1, T2, T6, T8 |
| RF-6 | T1, T2, T6, T8 |
| RF-7 | T1, T2, T6, T8 |
| RF-8 | T2, T6, T8 |
| RF-9 | T1, T2, T6, T8, T10 |
| RF-10 | T4, T8, T9 |
| RF-11 | T5, T8, T9 |
| RF-12 | T5, T8, T9 |
| RF-13 | T5, T8, T9 |
| RF-14 | T5, T8, T9 |
| RF-15 | T5, T8, T9 |
| RF-16 | T4, T5, T8, T9 |
| RF-17 | T4, T5, T8, T9 |
| RF-18 | T3, T8, T9 |
| RF-19 | T3, T8, T9 |
| RF-20 | T1, T3, T8 |
| RF-21 | T1, T3, T8 |
| RF-22 | T1, T3, T8 |
| RF-23 | T3, T8 |
| RF-24 | T1, T6, T8, T10 |
| RF-25 | T6, T8, T10 |
| RF-26 | T6, T8, T10 |
| RF-27 | T1, T6, T8, T10 |
| RF-28 | T1, T7, T8, T9 |
| RF-29 | T10 |
| RF-30 | T10 |
| RF-31 | T10 |
| RF-32 | T8, T9 |
| RF-33 | T8 |
