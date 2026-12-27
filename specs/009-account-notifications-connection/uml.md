# UML 009 — Conexión asíncrona de account-api con notifications-api para correos de cuenta

Diagramas del desarrollo descrito por `spec.md`, `plan.md` y `tasks.md` para `infra`: entrega de variables RabbitMQ a `account-api`, declaración idempotente del exchange `accounts` y las colas de `account.email` en la topología base, espera del Job `rabbitmq-topology` antes del contenedor principal y conservación de servicios, secretos y red existentes.

El outbox transaccional de `account-api` y el consumidor de `notifications-api` son responsabilidad de sus repositorios y quedan fuera de este corte; los diagramas muestran el contrato de infraestructura y el flujo asíncrono que habilita.

## Secuencia — despliegue, espera de topología y flujo asíncrono de correo de cuenta

```mermaid
sequenceDiagram
  autonumber
  actor OP as Operador
  participant KZ as kustomize build
  participant API as API server
  participant JOB as Job rabbitmq-topology (platform)
  participant RMQ as RabbitMQ (platform, AMQP 5672)
  participant ACC as account-api (apps)
  participant SEC as app-secrets (apps)
  participant NOTI as notifications-api (apps)
  participant SMTP as SMTP existente (Brevo / Mailpit)

  OP->>KZ: renderizar overlay Minikube o Hostinger
  KZ-->>API: base + overlay con Deployment account-api y Job rabbitmq-topology
  API->>JOB: crear y ejecutar Job rabbitmq-topology
  JOB->>RMQ: declarar exchange accounts (topic, durable)
  JOB->>RMQ: declarar account.email, account.email.retry (TTL 30s) y account.email.dlq (TTL 14d)
  JOB->>RMQ: binding account.email ← accounts/account.email
  JOB-->>API: salida 0, Job Completed
  API->>ACC: crear pod con RABBITMQ_* e initContainers de espera
  ACC->>API: initContainer espera job/rabbitmq-topology creado
  ACC->>API: initContainer espera job/rabbitmq-topology Completed
  Note over ACC: serviceAccountName: rabbitmq-topology-waiter<br/>automountServiceAccountToken: true
  API-->>ACC: Job Completed; arranca el contenedor principal
  ACC-->>SEC: secretKeyRef rabbitmq-password
  Note over ACC: RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local<br/>RABBITMQ_USERNAME=app · RABBITMQ_PASSWORD desde app-secrets<br/>sin NOTIFICATIONS_API_BASE_URL
  ACC->>RMQ: publicar en accounts con routing key account.email (outbox; fuera de infra)
  RMQ->>RMQ: entregar en la cola durable account.email
  alt mensaje rechazado con requeue=false
    RMQ->>RMQ: dead-letter a account.email.retry
    Note over RMQ: x-message-ttl=30000 (30 s)
    RMQ->>RMQ: al expirar vuelve a account.email
  end
  alt mensaje agotado enviado a la DLQ
    RMQ->>RMQ: retener en account.email.dlq
    Note over RMQ: x-message-ttl=1209600000 (14 días)
  end
  NOTI->>RMQ: consumir account.email (implementación futura en su repo)
  NOTI->>SMTP: enviar correo con SMTP_* existentes
  Note over NOTI: RABBITMQ_* y SMTP_* sin cambios en infra
```

## Estructura — manifiestos base/overlay y recursos involucrados

```mermaid
flowchart TB
  subgraph base["kubernetes/base"]
    TOPO["platform/rabbitmq-topology.yaml<br/>ConfigMap topology.py + Job rabbitmq-topology<br/>+ exchange accounts<br/>+ colas account.email / .retry / .dlq<br/>+ binding accounts/account.email"]
    RMQ["platform/rabbitmq.yaml<br/>StatefulSet rabbitmq<br/>usuario app · vhost friendly · AMQP 5672<br/>sin cambios"]
    NP["platform/network-policies.yaml<br/>platform-ingress<br/>apps/platform → TCP 5672<br/>sin cambios"]
    RBAC["rabbitmq-topology-rbac.yaml<br/>ServiceAccount rabbitmq-topology-waiter (apps)<br/>Role/RoleBinding jobs en platform<br/>sin cambios"]
    ACC["account-api/deployment.yaml<br/>serviceAccountName: rabbitmq-topology-waiter<br/>automountServiceAccountToken: true<br/>initContainers wait-for-rabbitmq-topology-job / wait-for-rabbitmq-topology<br/>RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local<br/>RABBITMQ_USERNAME=app<br/>RABBITMQ_PASSWORD ← app-secrets/rabbitmq-password"]
    NOTI["notifications-api/deployment.yaml<br/>RABBITMQ_* y SMTP_* existentes<br/>sin cambios"]
    PANEL["panel-api/deployment.yaml + ConfigMap<br/>NOTIFICATIONS_API_BASE_URL existente<br/>sin cambios"]
  end

  subgraph overlays["kubernetes/overlays"]
    MK["minikube<br/>patches/account-api/env-patch.yaml<br/>patches/account-api/live.yaml<br/>hereda base; conserva BROWSER_ORIGINS"]
    HO["hostinger<br/>account-api-env-patch.yaml<br/>hereda base; conserva BROWSER_ORIGINS"]
    MSEC["minikube/resources/secrets.yaml<br/>app-secrets · rabbitmq-password existente"]
    HSEC["hostinger/secrets.placeholder.yaml<br/>secrets.enc.yaml<br/>rabbitmq-password existente"]
  end

  subgraph runtime["Contrato asíncrono (apps fuera de este corte)"]
    ACCR["account-api<br/>outbox transaccional<br/>publica accounts/account.email"]
    NOTIR["notifications-api<br/>consumidor de account.email<br/>SMTP existente"]
  end

  TOPO -->|AMQP 5672| RMQ
  NP -.->|habilita apps y platform a 5672| RMQ
  ACC -->|usa| RBAC
  ACC -->|secretKeyRef| MSEC
  ACC -.->|secretKeyRef mismo contrato| HSEC
  MK -->|hereda y parchea env| ACC
  HO -->|hereda y parchea env| ACC
  ACC -.->|habilita publicación| ACCR
  ACCR -->|accounts/account.email| RMQ
  RMQ -->|account.email| NOTIR
  NOTIR -.->|SMTP_*| NOTI
  NOTI -.->|sin cambios| PANEL
```

## Recursos declarados en la topología RabbitMQ

| Elemento | Tipo | Durable | Argumentos / enlace |
|---|---|---|---|
| `accounts` | exchange topic | sí | routing key `account.email` |
| `account.email` | cola | sí | `x-dead-letter-exchange: ""` → `account.email.retry`; bound a `accounts`/`account.email` |
| `account.email.retry` | cola | sí | `x-message-ttl: 30000` (30 s); `x-dead-letter-exchange: ""` → `account.email` |
| `account.email.dlq` | cola | sí | `x-message-ttl: 1209600000` (14 días) |

La topología conserva sin cambios los exchanges `orders`, `stock` y `payments`, las colas y enlaces existentes de venta, stock y pagos, y el `Job` idempotente que queda `Completed` para los `initContainers`.

## Variables y conservación

| Servicio | Configuración relevante en este corte |
|---|---|
| `account-api` | `RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local`; `RABBITMQ_USERNAME=app`; `RABBITMQ_PASSWORD` desde `app-secrets`/`rabbitmq-password`; sin `NOTIFICATIONS_API_BASE_URL`; conserva DB, Google, S3, `BROWSER_ORIGINS`, sesión, URL pública, telemetría y JVM |
| `notifications-api` | `RABBITMQ_*` y `SMTP_*` existentes sin cambios |
| `panel-api` | `NOTIFICATIONS_API_BASE_URL` existente sin cambios |
| `app-secrets` / `platform-secrets` | `rabbitmq-password` ya existente; sin claves nuevas ni cambios en `secrets.enc.yaml` |
| Red | `platform-ingress` existente con TCP `5672` desde `apps` y `platform`; sin puertos ni políticas nuevas |

## Rutas de archivos

| Recurso | Ruta |
|---|---|
| Variables RabbitMQ, ServiceAccount, token e `initContainers` de `account-api` | `kubernetes/base/account-api/deployment.yaml` |
| Topología RabbitMQ `accounts`/`account.email` | `kubernetes/base/platform/rabbitmq-topology.yaml` |
| ServiceAccount y RBAC reutilizados sin cambios | `kubernetes/base/rabbitmq-topology-rbac.yaml` |
| Conectividad RabbitMQ existente sin cambios | `kubernetes/base/platform/network-policies.yaml` |
| Parches de entorno de `account-api` sin cambios de RabbitMQ | `kubernetes/overlays/minikube/patches/account-api/env-patch.yaml`, `kubernetes/overlays/hostinger/account-api-env-patch.yaml` |
| Configuración de `notifications-api` y `panel-api` sin cambios | `kubernetes/base/notifications-api/deployment.yaml`, `kubernetes/base/panel-api/deployment.yaml` |
| Secretos existentes sin cambios | `kubernetes/overlays/minikube/resources/secrets.yaml`, `kubernetes/overlays/hostinger/secrets.placeholder.yaml`, `kubernetes/overlays/hostinger/secrets.enc.yaml` |

No hay cambios de código de aplicaciones, Terraform, CI/CD, Ingress, DNS, certificados ni documentación en `docs/` en este corte; el gate de calidad es `make verify`.
