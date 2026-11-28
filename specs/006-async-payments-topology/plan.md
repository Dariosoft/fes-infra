# Plan 006 — Topología de pagos asíncronos

## Enfoque
Todo vive en la base Kustomize; los overlays no duplican manifiestos. Se extiende el `Job`
`rabbitmq-topology` y el `Job` `kafka-topology` existentes y se ajusta solo el Deployment de
`payment-api`.

## RabbitMQ (RF-1–RF-7, RF-9, RF-14)
- `kubernetes/base/platform/rabbitmq-topology.yaml` (`topology.py`):
  - Agregar exchange `payments` (topic) a `EXCHANGES`.
  - Agregar colas durables `payment.process`, `payment.process.retry` (TTL 30 s → `payment.process`)
    y `payment.process.dlq` (TTL 14 días).
  - Agregar colas durables `stock.release`, `stock.release.retry` (TTL 30 s → `stock.release`) y
    `stock.release.dlq` (TTL 14 días).
  - Bindings: `payment.process` ← `payments/payment.process`; `stock.release` ←
    `orders/stock.release`.
  - La declaración sigue siendo idempotente y conserva los recursos existentes (RF-13).

## Kafka (RF-8, RF-9)
- `kubernetes/base/platform/kafka-topology.yaml`: crear también `payments.events` (3 particiones,
  RF 1) y fijar `retention.ms=604800000`, `cleanup.policy=delete`, con `--if-not-exists`.

## Cableado de payment-api (RF-10–RF-12, RF-16)
- `kubernetes/base/payment-api/deployment.yaml`:
  - `KAFKA_BOOTSTRAP_SERVERS=kafka.platform.svc.cluster.local:9092`.
  - `serviceAccountName: rabbitmq-topology-waiter`, `automountServiceAccountToken: true`.
  - `initContainers` que esperan `job/rabbitmq-topology` y `job/kafka-topology` (create+complete).
  - Se conservan probes, recursos y securityContext.
- Overlays Minikube/Hostinger heredan la base (RF-12).

## Documentación y verificación
- Actualizar `docs/validation.md` y `docs/stack` con los nombres nuevos y los comandos de
  verificación.
- `kustomize build` de ambos overlays, `make validate`, `make lint`, `make policy`,
  `make consistency` y conteo de recursos.
