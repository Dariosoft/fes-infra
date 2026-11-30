# Spec 006 — Topología de pagos asíncronos en RabbitMQ y Kafka

## Contexto y objetivo

La Fase 3 necesita que el webhook de pago llegue como comando a `payment-api`, que la compensación
de stock llegue a `catalog-api`, y que los eventos de pago viajen como log de dominio en Kafka. Sin
una topología durable y reproducible, el flujo no puede reintentar ni sobrevivir reinicios. Esta
spec declara exchanges, colas, reintentos, DLQ, el topic `payments.events` y el cableado de
`payment-api`; no implementa productores ni consumidores.

## Usuarios / actores

- Operador de infraestructura en Minikube y Hostinger.
- `payment-api`, productor y consumidor de `payment.process` y productor a `payments.events`.
- `order-api`, productor de `stock.release` y consumidor de `payments.events`.
- `catalog-api`, consumidor de `stock.release`.
- `notifications-api` y `analytics-api`, consumidores de `orders.events`.
- RabbitMQ y Kafka como brokers.

## Historias de usuario

- H1: Como `payment-api` quiero una cola de comandos con reintentos y DLQ.
- H2: Como `order-api` quiero un destino durable para el comando de liberación de stock.
- H3: Como consumidores quiero un topic de eventos de pago estable.
- H4: Como operador quiero que un despliegue limpio cree la topología antes que las aplicaciones.

## Requisitos funcionales (criterios de aceptación en EARS)

- RF-1: EL SISTEMA dispondrá del exchange durable `payments` de tipo topic.
- RF-2: EL SISTEMA dispondrá de la cola durable `payment.process` enlazada a `payments` con routing key `payment.process`.
- RF-3: EL SISTEMA dispondrá de la cola durable `payment.process.retry` con TTL de 30 s que devuelve a `payment.process`.
- RF-4: EL SISTEMA dispondrá de la cola durable `payment.process.dlq` con retención de 14 días.
- RF-5: EL SISTEMA dispondrá de la cola durable `stock.release` enlazada al exchange existente `orders` con routing key `stock.release`.
- RF-6: EL SISTEMA dispondrá de la cola durable `stock.release.retry` con TTL de 30 s que devuelve a `stock.release`.
- RF-7: EL SISTEMA dispondrá de la cola durable `stock.release.dlq` con retención de 14 días.
- RF-8: EL SISTEMA declarará el topic Kafka `payments.events` con 3 particiones, factor de replicación 1 y retención de 7 días.
- RF-9: CUANDO se aplique la topología más de una vez, EL SISTEMA no duplicará exchanges, colas, bindings ni topics.
- RF-10: EL SISTEMA entregará a `payment-api` la variable `KAFKA_BOOTSTRAP_SERVERS`.
- RF-11: CUANDO arranque un pod de `payment-api`, EL SISTEMA esperará a que `job/rabbitmq-topology` y `job/kafka-topology` existan y completen antes del contenedor principal.
- RF-12: EL SISTEMA aplicará la misma topología de RabbitMQ y Kafka en Minikube y Hostinger desde la base, sin duplicar manifiestos.
- RF-13: EL SISTEMA conservará sin cambios los exchanges, colas y topics existentes `orders`, `stock`, `seller.notify`, `order.stock-results` y `orders.events`.
- RF-14: EL SISTEMA no abrirá puertos ni políticas de red nuevos; reutilizará RabbitMQ 5672 y Kafka 9092 ya permitidos.
- RF-15: EL SISTEMA no incluirá credenciales en claro en manifiestos ni en logs.
- RF-16: EL SISTEMA mantendrá el `Job` de topología `Completed` para que los `initContainers` puedan observarlo en reinicios posteriores.

## Requisitos no funcionales

- Paridad Minikube / Hostinger desde la base Kustomize.
- Topología idempotente y durable.
- Reintentos de 30 s con máximo 5 intentos y DLQ de 14 días.
- Broker Kafka único en KRaft, sin Zookeeper.
- Sin SASL ni TLS internos en este corte.

## Casos límite

- Reinicio del broker con mensajes en cola: se conservan las colas durables y los mensajes no caducados.
- Aplicación repetida de la topología: no duplica recursos ni falla.
- Kafka no disponible al crear el topic: el Job reintenta y falla visiblemente.
- Volume de Kafka perdido: el Job recrea el topic.
- Pod de `payment-api` creado antes del Job: queda en `Init`, no en `CrashLoopBackOff`.
- Topic con particiones o retención distintas: el Job falla visiblemente.

## Fuera de alcance

- Implementar webhook, intentos, consumidores, estados o compensación en las APIs.
- Declarar topics distintos de `payments.events`.
- Habilitar SASL, TLS o múltiples brokers.
- Schema Registry y contratos Avro/Protobuf.
- Cambiar la topología existente de las fases 1 y 2.
- Cambiar el comportamiento HTTP de las aplicaciones.

## Criterios de finalización

- `kustomize build` de ambos overlays muestra el exchange `payments`, las seis colas nuevas, el topic `payments.events`, las envs y los `initContainers` de `payment-api`.
- `make validate`, `make policy`, `make lint` y `make consistency` en verde.
- `make deploy` deja los jobs `rabbitmq-topology` y `kafka-topology` completos y `payment-api` saludable.
- El topic `payments.events` existe con 3 particiones y retención de 7 días.

## Dudas abiertas

Ninguna.

## Decisiones resueltas

- El comando de pago usa un exchange nuevo `payments`; la compensación de stock reutiliza el exchange `orders` con routing key `stock.release`.
- Los eventos de pago usan un topic nuevo `payments.events`.
- `payment-api` espera ambos jobs de topología antes de arrancar.
