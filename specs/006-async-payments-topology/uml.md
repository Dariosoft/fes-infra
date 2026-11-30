# UML 006 — infra

## Topología

```mermaid
flowchart LR
  provider[provider] --> paymentApi[payment-api]
  paymentApi -->|comando| paymentsEx{payments}
  paymentsEx --> paymentProcess[[payment.process]]
  paymentProcess -.fallo.-> retry1[[payment.process.retry]] -.TTL 30s.-> paymentProcess
  paymentProcess -.agotado.-> dlq1[[payment.process.dlq]]
  orderApi[order-api] -->|comando| ordersEx{orders}
  ordersEx --> stockRelease[[stock.release]]
  stockRelease -.fallo.-> retry2[[stock.release.retry]] -.TTL 30s.-> stockRelease
  stockRelease -.agotado.-> dlq2[[stock.release.dlq]]
  paymentApi -->|eventos| paymentsTopic[(payments.events)]
  ordersEx -->|order.placed| stockReserve[[stock.reserve]]
  ordersEx -->|order.placed| sellerNotify[[seller.notify]]
```

## Recursos

```mermaid
flowchart TB
  base[kubernetes/base] --> rabbitJob[platform/rabbitmq-topology Job]
  base --> kafkaJob[platform/kafka-topology Job]
  base --> paymentDeploy[payment-api Deployment]
  paymentDeploy --> env[KAFKA_BOOTSTRAP_SERVERS]
  paymentDeploy --> init[initContainers wait jobs]
  overlayM[overlays/minikube] -->|hereda| base
  overlayH[overlays/hostinger] -->|hereda| base
```
