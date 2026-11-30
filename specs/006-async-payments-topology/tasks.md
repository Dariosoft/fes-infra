# Tasks 006 — Topología de pagos asíncronos

- [ ] T1. Extender `EXCHANGES`, `QUEUES` y `BINDINGS` de `rabbitmq-topology.yaml` (RF-1–RF-7, RF-9). Done when: `kustomize build` muestra un solo ConfigMap/Job y los nombres nuevos.
- [ ] T2. Extender `kafka-topology.sh` para declarar `payments.events` (RF-8, RF-9). Done when: el script describe ambos topics y es idempotente.
- [ ] T3. Cablear `payment-api`: `KAFKA_BOOTSTRAP_SERVERS`, ServiceAccount e `initContainers` (RF-10, RF-11, RF-16). Done when: `kustomize build ... | grep -c wait-for-kafka-topology` refleja el cambio.
- [ ] T4. Verificar paridad y no regresión (RF-12–RF-15). Done when: `make validate`, `make lint`, `make policy` y `make consistency` en verde.
- [ ] T5. Actualizar `docs/validation.md` con los nombres y comandos nuevos. Done when: la documentación lista colas y topic.
