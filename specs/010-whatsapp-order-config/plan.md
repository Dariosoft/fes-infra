# Plan 010 — Configuración, secretos y red para pedidos por WhatsApp

## Resumen

Entregar a `panel-api` la URL interna de `order-api` (`ORDER_API_BASE_URL`), a `order-api` las URL internas de `account-api` y `catalog-api` (`ACCOUNT_API_BASE_URL`, `CATALOG_API_BASE_URL`) y a `notifications-api` la URL interna de `account-api`, el origen público de la tienda, la configuración de WhatsApp Cloud API y el token desde `app-secrets` (`WHATSAPP_API_BASE_URL`, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_TEMPLATE_NAME`, `WHATSAPP_TEMPLATE_LANGUAGE`, `WHATSAPP_ACCESS_TOKEN`). Las variables comunes se declaran en `kubernetes/base` y los overlays solo aplican sus diferencias: Minikube sobrescribe `PUBLIC_STORE_BASE_URL` con el origen local y Hostinger sobrescribe `WHATSAPP_PHONE_NUMBER_ID` y la plantilla si cambian con los valores reales documentados. Se agrega `whatsapp-access-token` a `app-secrets` de Minikube y al placeholder de Hostinger con `REPLACE_ME`, y se cifra el placeholder con SOPS en `secrets.enc.yaml`. Se documenta el procedimiento operativo en `docs/whatsapp-cloud-api.md` y se referencia desde `docs/secrets.md`. Se verifica que las llamadas internas en `apps` ya estén permitidas en el puerto `8080` sin abrir tráfico fuera del namespace. No se tocan Ingress, DNS, TLS, Terraform, CI/CD, topología de mensajería, código de aplicaciones ni el esquema/fila de `shop_specs`; el gate de calidad es `make verify`.

## Decisiones de diseño

- **Variables comunes en la base.** `kubernetes/base/panel-api/deployment.yaml` (ConfigMap `panel-api-config`), `kubernetes/base/order-api/deployment.yaml` y `kubernetes/base/notifications-api/deployment.yaml` concentran las variables nuevas. Ambos overlays heredan la base sin duplicar manifiestos completos.
- **Valores de WhatsApp de desarrollo en base/Minikube.** `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, `WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` y `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME` viven en la base y los hereda Minikube.
- **Sobrescrituras de Hostinger.** Hostinger hereda la base y sobrescribe `WHATSAPP_PHONE_NUMBER_ID` y, solo si difieren, `WHATSAPP_TEMPLATE_NAME` y/o `WHATSAPP_TEMPLATE_LANGUAGE` con los valores reales documentados en `docs/whatsapp-cloud-api.md`. No se inventan valores ni se versionan tokens reales.
- **Origen público en base con sobrescritura local.** `PUBLIC_STORE_BASE_URL` se declara en la base con el origen de Hostinger (`https://market.friendly-e-shop.cloud`), siguiendo el mismo patrón que el SMTP de la base, y el parche de `notifications-api` de Minikube lo sobrescribe con `https://market.friendly-e-shop.duckdns.org`. Hostinger lo hereda sin duplicarlo.
- **Token en `app-secrets` con placeholder cifrado.** Se agrega la clave `whatsapp-access-token` con `REPLACE_ME` en `kubernetes/overlays/minikube/resources/secrets.yaml` y en `kubernetes/overlays/hostinger/secrets.placeholder.yaml`. En `kubernetes/overlays/hostinger/secrets.enc.yaml` se cifra el placeholder `REPLACE_ME` con SOPS y age usando el recipient existente. El operador reemplaza el token real y recifra antes de un deploy real, según `docs/whatsapp-cloud-api.md`.
- **Variables obligatorias al arranque.** `notifications-api` recibe en ambos entornos `ACCOUNT_API_BASE_URL`, `PUBLIC_STORE_BASE_URL`, `WHATSAPP_API_BASE_URL`, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_TEMPLATE_NAME`, `WHATSAPP_TEMPLATE_LANGUAGE` y `WHATSAPP_ACCESS_TOKEN`; si faltan o son inválidas el pod no inicia. El envío por email cuando `shop_specs.contact_method` es email reutiliza el SMTP existente (`SMTP_*`) sin variables nuevas.
- **Red existente suficiente.** Las NetworkPolicy `apps-ingress` de `kubernetes/overlays/minikube/resources/network-policies.yaml` y `kubernetes/overlays/hostinger/network-policy.yaml` ya permiten el ingreso desde el namespace `apps` hacia pods de `apps` en todos los puertos, incluido TCP `8080`. No se agregan puertos, hosts, políticas ni tráfico fuera de `apps`; no se restringen flujos internos existentes.
- **Sin cambios de mensajería ni de aplicaciones.** No se tocan `kubernetes/base/platform/rabbitmq-topology.yaml`, `kafka-topology.yaml`, `rabbitmq.yaml`, `kafka.yaml` ni Jobs de topología. `order-api` con multimoneda/totales por moneda, `panel-api` con sesión/query params y `shop_specs` con su fila única por tienda (`id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null, `contact_method` not null con valor por defecto email y valores email/whatsapp) creada con la tienda y sembrada para tiendas existentes son cambios de aplicación que no alteran la configuración de infraestructura.
- **Documentación operativa.** `docs/whatsapp-cloud-api.md` documenta cuenta/aplicación de Meta, obtención del token, valores manuales y por entorno, actualización del secreto con SOPS, recifrado y reinicio de pods de `notifications-api`; `docs/secrets.md` lo referencia.

## Estado de partida

- `kubernetes/base/panel-api/deployment.yaml` declara el ConfigMap `panel-api-config` con `ALLOWED_HOSTS`, `ACCOUNT_API_BASE_URL`, `CATALOG_API_BASE_URL` y variables `OTEL_*`; no tiene `ORDER_API_BASE_URL`. Los parches de `panel-api` en Minikube y Hostinger agregan `PANEL_PUBLIC_ORIGIN`, `ACCOUNTS_PUBLIC_BASE_URL`, `ANALYTICS_API_BASE_URL` y `NOTIFICATIONS_API_BASE_URL`.
- `kubernetes/base/order-api/deployment.yaml` ya contiene `DATABASE_*`, `RABBITMQ_*`, `KAFKA_BOOTSTRAP_SERVERS`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`, `initContainers` de espera de topologías y postura de seguridad; no tiene `ACCOUNT_API_BASE_URL` ni `CATALOG_API_BASE_URL`.
- `kubernetes/base/notifications-api/deployment.yaml` ya contiene `DATABASE_*`, `KAFKA_BOOTSTRAP_SERVERS`, `RABBITMQ_*`, `SMTP_*`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`, `initContainers` y postura de seguridad; no tiene `ACCOUNT_API_BASE_URL`, `PUBLIC_STORE_BASE_URL`, `WHATSAPP_*` ni `WHATSAPP_ACCESS_TOKEN`.
- `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml` solo sobrescribe `SMTP_HOST`, `SMTP_PORT`, `SMTP_STARTTLS` y elimina `SMTP_USERNAME`/`SMTP_PASSWORD`; no define `PUBLIC_STORE_BASE_URL`. No existe un parche de entorno de `notifications-api` en Hostinger.
- `kubernetes/base/platform/network-policies.yaml` solo declara `platform-ingress` (PostgreSQL `5432`, RabbitMQ `5672`, MinIO `9000`, Kafka `9092` desde `apps`/`platform` y observability). Los overlays declaran `apps-ingress` permitiendo ingreso desde `apps` (además de `ingress-nginx`/`kube-system` y `observability` en Minikube; `kube-system` y `observability` en Hostinger), por lo que las cinco llamadas internas en `8080` ya están cubiertas.
- `kubernetes/overlays/minikube/resources/secrets.yaml` (`app-secrets`) y `kubernetes/overlays/hostinger/secrets.placeholder.yaml` no tienen `whatsapp-access-token`. `kubernetes/overlays/hostinger/secrets.enc.yaml` está cifrado con SOPS/age y no tiene la clave.
- `docs/whatsapp-cloud-api.md` no existe. `docs/secrets.md` lista las claves de `app-secrets` y no referencia WhatsApp; `docs/hostinger-secrets.md` y `docs/email-smtp.md` son el patrón de procedimiento SOPS y reinicio de pods.
- `scripts/checks/consistency.py` exige que cada `secretKeyRef` de base exista en el placeholder de Hostinger; al añadir `app-secrets/whatsapp-access-token` en la base hay que añadir la clave al placeholder para que `make consistency` siga en verde.
- `scripts/checks/secret-hygiene.sh` solo admite `stringData` en claro en el overlay de Minikube y en `secrets.placeholder.yaml`; `secrets.enc.yaml` debe contener `ENC[`.

## Alcance y límites

**En alcance (repositorio `infra`):**

- Variables nuevas en `kubernetes/base/panel-api/deployment.yaml`, `kubernetes/base/order-api/deployment.yaml` y `kubernetes/base/notifications-api/deployment.yaml`.
- Parche de Minikube para `PUBLIC_STORE_BASE_URL` local en `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml`.
- Parche nuevo de Hostinger `kubernetes/overlays/hostinger/notifications-api-env-patch.yaml` para los valores reales de WhatsApp documentados y su inclusión en `kubernetes/overlays/hostinger/kustomization.yaml`.
- Clave `whatsapp-access-token` en `kubernetes/overlays/minikube/resources/secrets.yaml`, `kubernetes/overlays/hostinger/secrets.placeholder.yaml` y `kubernetes/overlays/hostinger/secrets.enc.yaml` (placeholder cifrado).
- Documento nuevo `docs/whatsapp-cloud-api.md` y referencia en `docs/secrets.md`.
- Verificación de las NetworkPolicy `apps-ingress` existentes para los flujos internos en `8080` sin cambios de exposición.
- Validación con `make verify` y, si el clúster está disponible, despliegue local sin pasos manuales de token real.

**Fuera de alcance (respeta la spec):**

- Implementar en `notifications-api` la elección WhatsApp/email, el envío por WhatsApp Cloud API, plantillas, SMTP de pedidos o el manejo de `shop_specs`.
- Implementar en `order-api` ítems de varias monedas o totales por moneda; no cambia la infraestructura.
- Implementar en `panel-api` resolución de sesión o reenvío de query params; solo se entrega `ORDER_API_BASE_URL`.
- Crear el esquema de `shop_specs` (una fila por tienda: `id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null, `contact_method` not null con valor por defecto email y valores email/whatsapp, sin `label`, `value`, `type`, `description`, `extras` ni metadatos) ni su fila inicial o siembra para tiendas existentes con owner email, `contact_method` email y `whatsapp_phone` null.
- Crear objetos `Secret` nuevos, modificar claves distintas de `whatsapp-access-token`, escribir tokens reales en claro o modificar `SMTP_*` existentes.
- Cambiar la topología Kafka/RabbitMQ, crear exchanges, colas, routing keys, topics o Jobs de topología; tocar Ingress, DNS, TLS, Terraform o CI/CD.
- Modificar código de aplicaciones.

## Skills y convenciones a respetar

- **k8s-manifest-generator / base+overlay:** las variables comunes viven en `kubernetes/base/*/deployment.yaml`; los overlays usan parches pequeños. Se conservan probes, límites, `readOnlyRootFilesystem`, `runAsNonRoot`, `seccompProfile`, `capabilities.drop`, `initContainers` y `automountServiceAccountToken` existentes.
- **k8s-custom-good-practices:** no se tocan `Makefile` ni scripts; los parches de Minikube siguen en `kubernetes/overlays/minikube/patches/notifications-api/`. El parche de Hostinger sigue el patrón de `account-api-env-patch.yaml`, `catalog-api-env-patch.yaml` y `panel-api-env-patch.yaml`.
- **secrets-management / `docs/secrets.md`:** nunca se versiona un token real en claro. El placeholder cifrado usa SOPS + age con el recipient de `.sops.yaml`; `scripts/checks/secret-hygiene.sh` y `scripts/checks/consistency.py` deben permanecer en verde. El procedimiento manual se documenta como en `docs/hostinger-secrets.md` y `docs/email-smtp.md`.
- **deployment-pipeline-design / `docs/ci-cd.md`:** sin cambios de pipeline; el gate es `make verify`.
- **Políticas (`policy/`):** no se modifica `policy/`; los Deployments siguen cumpliendo `k8s.rego` en ambos overlays y `production.rego` en Hostinger.
- **Terraform:** sin cambios; no aplican reglas de módulos ni estilo Terraform nuevos.
- **OpenTelemetry:** sin cambios de telemetría.

## Desglose técnico por RF

### 1. Variables de `panel-api` y `order-api` en la base (RF-1, RF-2, RF-3, RF-15, RF-16, RF-17, RF-39, RF-40, RF-47, RF-48)

1. En `kubernetes/base/panel-api/deployment.yaml`, dentro del `ConfigMap` `panel-api-config`, agregar `ORDER_API_BASE_URL: http://order-api.apps.svc.cluster.local:8080` sin modificar `ALLOWED_HOSTS`, `ACCOUNT_API_BASE_URL`, `CATALOG_API_BASE_URL` ni `OTEL_*` (RF-1, RF-15, RF-39).
2. En `kubernetes/base/order-api/deployment.yaml`, en `containers[0].env` de `order-api`, agregar sin reescribir las existentes:
   - `ACCOUNT_API_BASE_URL` con `value: http://account-api.apps.svc.cluster.local:8080` (RF-2, RF-15).
   - `CATALOG_API_BASE_URL` con `value: http://catalog-api.apps.svc.cluster.local:8080` (RF-3, RF-15).
3. Conservar intactas las variables previas de `order-api` (`DATABASE_*`, `RABBITMQ_*`, `KAFKA_BOOTSTRAP_SERVERS`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`), sus `initContainers`, probes, recursos y `securityContext` (RF-40).
4. No modificar los parches de `panel-api` en `kubernetes/overlays/minikube/patches/panel-api/env-patch.yaml` ni `kubernetes/overlays/hostinger/panel-api-env-patch.yaml`; ambos heredan `ORDER_API_BASE_URL` de la base y conservan sus claves (RF-16, RF-17, RF-39).
5. No agregar configuración para multimoneda/totales por moneda de `order-api` (RF-47) ni para sesión/query params de `panel-api` más allá de `ORDER_API_BASE_URL` (RF-48).

### 2. Variables de `notifications-api` y parches por entorno (RF-4, RF-5, RF-6, RF-7, RF-8, RF-9, RF-10, RF-11, RF-12, RF-13, RF-14, RF-15, RF-16, RF-17, RF-41, RF-45, RF-46)

1. En `kubernetes/base/notifications-api/deployment.yaml`, en `containers[0].env` de `notifications-api`, agregar sin reescribir las existentes:
   - `ACCOUNT_API_BASE_URL` con `value: http://account-api.apps.svc.cluster.local:8080` (RF-4, RF-15).
   - `PUBLIC_STORE_BASE_URL` con `value: https://market.friendly-e-shop.cloud` (RF-5, RF-7, RF-15, RF-17).
   - `WHATSAPP_API_BASE_URL` con `value: https://graph.facebook.com` (RF-8, RF-15).
   - `WHATSAPP_PHONE_NUMBER_ID` con `value: REPLACE_ME` (RF-9, RF-15).
   - `WHATSAPP_TEMPLATE_NAME` con `value: order_placed` (RF-10, RF-15).
   - `WHATSAPP_TEMPLATE_LANGUAGE` con `value: es_AR` (RF-11, RF-15).
   - `WHATSAPP_ACCESS_TOKEN` con `valueFrom.secretKeyRef: {name: app-secrets, key: whatsapp-access-token}` (RF-14).
2. Conservar intactas las variables previas de `notifications-api`: `DATABASE_*`, `KAFKA_BOOTSTRAP_SERVERS`, `RABBITMQ_*`, `SMTP_*`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`, `initContainers`, probes, recursos y `securityContext` (RF-41). No se agregan variables de entorno para el envío por email que reutiliza el SMTP existente (RF-45).
3. En `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml`, agregar `PUBLIC_STORE_BASE_URL` con `value: https://market.friendly-e-shop.duckdns.org` en el mismo parche de `env` de `notifications-api`, conservando las sobrescrituras SMTP locales y las eliminaciones de `SMTP_USERNAME`/`SMTP_PASSWORD` (RF-6, RF-16). No duplicar las variables `WHATSAPP_*` ni `ACCOUNT_API_BASE_URL` en el parche: se heredan de la base (RF-9, RF-10, RF-11, RF-15, RF-16).
4. Crear `kubernetes/overlays/hostinger/notifications-api-env-patch.yaml` como parche `Deployment/notifications-api` en `apps` que sobrescriba en `containers[0].env`:
   - `WHATSAPP_PHONE_NUMBER_ID` con el valor real documentado en `docs/whatsapp-cloud-api.md` (RF-12).
   - `WHATSAPP_TEMPLATE_NAME` y/o `WHATSAPP_TEMPLATE_LANGUAGE` solo si los valores reales documentados difieren de `order_placed`/`es_AR` (RF-13).
   - `PUBLIC_STORE_BASE_URL` no se sobrescribe en Hostinger porque hereda `https://market.friendly-e-shop.cloud` de la base (RF-7, RF-17); si el valor base cambiara, este parche es el punto único de sobrescritura.
5. Agregar `notifications-api-env-patch.yaml` a `patches` en `kubernetes/overlays/hostinger/kustomization.yaml` sin alterar las demás entradas (RF-12, RF-13, RF-17).
6. No agregar ni quitar variables en los parches de `account-api` ni `catalog-api`; `notifications-api` recibe en ambos entornos todas las variables obligatorias al arranque (RF-46).

### 3. Secreto `whatsapp-access-token` en `app-secrets` (RF-14, RF-18, RF-19, RF-20, RF-21, RF-22)

1. En `kubernetes/overlays/minikube/resources/secrets.yaml`, dentro de `stringData` del Secret `app-secrets`, agregar `whatsapp-access-token: REPLACE_ME` (RF-18). No modificar las claves existentes.
2. En `kubernetes/overlays/hostinger/secrets.placeholder.yaml`, dentro de `stringData` del Secret `app-secrets`, agregar `whatsapp-access-token: REPLACE_ME` (RF-19). No modificar las demás claves ni los otros Secrets.
3. En `kubernetes/overlays/hostinger/secrets.enc.yaml`, agregar la clave `whatsapp-access-token` cifrada con SOPS/age, cuyo valor descifrado sea `REPLACE_ME`, usando el recipient existente de `.sops.yaml` y conservando las demás claves cifradas (RF-20, RF-21). Procedimiento reproducible con el patrón de `docs/hostinger-secrets.md`: copiar el placeholder con la clave nueva a la ubicación temporal, ejecutar `AGE_RECIPIENT=age18e5tdf5v5r5nj9p2zf3zem5wlthv4fzzn8zncdefgwmtehs8r9dsax6a7l ./scripts/secrets/encrypt.sh`, restaurar `secrets.placeholder.yaml` con `git checkout --` y confirmar con `sops -d` que no hay tokens reales y que la clave existe cifrada.
4. No escribir ningún token real de WhatsApp en texto claro en el repositorio ni en la documentación (RF-21). El operador reemplaza el token real y recifra antes de un deploy real según `docs/whatsapp-cloud-api.md` (RF-22).
5. Confirmar que `scripts/checks/consistency.py` encuentra `app-secrets/whatsapp-access-token` en el placeholder de Hostinger y que `scripts/checks/secret-hygiene.sh` sigue en verde (RF-14, RF-21).

### 4. Documentación operativa de WhatsApp Cloud API (RF-23, RF-24, RF-25, RF-26, RF-27, RF-28, RF-45, RF-46)

1. Crear `docs/whatsapp-cloud-api.md` con:
   - Configuración manual de la cuenta y aplicación de WhatsApp Cloud API en Meta (crear app, agregar WhatsApp, vincular número, obtener identificador de número y plantilla) (RF-23).
   - Cómo obtener y usar el token de acceso de WhatsApp Cloud API, sin pegar tokens reales en el repositorio (RF-24).
   - Tabla de variables y valores: `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, valores de desarrollo en base/Minikube (`WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR`, `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME`) y sobrescrituras reales de Hostinger documentadas para `WHATSAPP_PHONE_NUMBER_ID` y plantilla si cambian (RF-25).
   - Nota de que `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` son obligatorias al arranque de `notifications-api`; si faltan o son inválidas el pod no inicia; el envío por email según `shop_specs.contact_method` reutiliza el SMTP existente sin variables nuevas (RF-45, RF-46).
   - Procedimiento de actualización de `app-secrets/whatsapp-access-token` con SOPS y recifrado antes de un deploy real, siguiendo `docs/hostinger-secrets.md`, con verificación de que el placeholder cifrado contiene `REPLACE_ME` hasta que el operador cargue el token real (RF-26, RF-22).
   - Reinicio y espera del rollout de `notifications-api` tras actualizar el secreto y verificación sin imprimir valores (RF-27).
2. En `docs/secrets.md`, agregar `whatsapp-access-token` en la lista de claves a reemplazar/cifrar y una referencia a `docs/whatsapp-cloud-api.md` (RF-28). Conservar las referencias existentes a `email-smtp.md`, `hostinger-secrets.md`, `product-images.md` y `shop-images.md`.
3. No documentar cambios de esquema de `shop_specs` (una fila por tienda con `id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null y `contact_method` not null con valor por defecto email y valores email/whatsapp), multimoneda de `order-api` ni sesión/query params de `panel-api` como tareas de infraestructura; solo el contexto necesario y la remisión a los repositorios de aplicación cuando aplique.

### 5. Conectividad interna en `apps` (RF-29, RF-30, RF-31, RF-32, RF-33, RF-34, RF-35)

1. Verificar que `kubernetes/overlays/minikube/resources/network-policies.yaml` (`apps-ingress`) y `kubernetes/overlays/hostinger/network-policy.yaml` (`apps-ingress`) incluyen `namespaceSelector` con `kubernetes.io/metadata.name: apps`, permitiendo el tráfico entre pods de `apps` en TCP `8080`. Con eso quedan cubiertos `order-api`→`account-api`, `order-api`→`catalog-api`, `notifications-api`→`account-api`, `panel-api`→`order-api` y `panel-api`→`account-api` (RF-29 a RF-33).
2. No modificar las NetworkPolicy si el render confirma la cobertura; si se editaran, solo podrían ampliar reglas dentro de `apps` sin restringir flujos existentes (RF-34).
3. No modificar `kubernetes/base/platform/network-policies.yaml` (`platform-ingress`), las reglas de `observability` ni exponer tráfico fuera de `apps` (RF-35).

### 6. Conservación de mensajería, secretos, configuración pública y aplicaciones (RF-36, RF-37, RF-38, RF-39, RF-40, RF-41, RF-42, RF-43, RF-44, RF-47, RF-48, RF-49)

1. No modificar `kubernetes/base/platform/rabbitmq-topology.yaml`, `kubernetes/base/platform/kafka-topology.yaml`, `kubernetes/base/platform/rabbitmq.yaml` ni `kubernetes/base/platform/kafka.yaml`; se conservan `orders.events`, `seller.notify`, `stock.reserve`, `stock.release`, `order.stock-results` y los Jobs existentes (RF-36 a RF-38).
2. Conservar sin cambios las variables previas de `panel-api`, `order-api`, `notifications-api` y del resto de servicios, y los secretos existentes distintos de `whatsapp-access-token` (RF-39 a RF-42).
3. No tocar Ingress (`kubernetes/base` no tiene; overlays `ingress.yaml`, `grafana-ingress.yaml`), DNS, TLS/cert-manager, Terraform ni `.github/`/CI-CD (RF-43).
4. No modificar código de aplicaciones, contratos internos, el esquema o la fila por tienda de `shop_specs`, la lógica multimoneda de `order-api` ni la sesión/query params de `panel-api`; la infraestructura solo entrega configuración, secretos, red y documentación (RF-44, RF-47, RF-48, RF-49).

### 7. Validación y verificación (RF-50 y apoyo a todos los RF)

1. Ejecutar `make verify` (validate + lint + policy + consistency) en verde (RF-50):
   - `validate` renderiza ambos overlays con `kustomize build` y valida con `kubeconform -strict`.
   - `lint` y `scripts/checks/secret-hygiene.sh` confirman que no hay secretos reales en claro y que `secrets.enc.yaml` está cifrado.
   - `policy` confirma que los Deployments siguen cumpliendo `policy/k8s.rego` y `policy/production.rego`.
   - `consistency` confirma que `app-secrets/whatsapp-access-token` existe en el placeholder de Hostinger.
2. Inspeccionar `kustomize build kubernetes/overlays/minikube` y `kustomize build kubernetes/overlays/hostinger`:
   - `panel-api` contiene `ORDER_API_BASE_URL=http://order-api.apps.svc.cluster.local:8080` y conserva sus variables (RF-1, RF-39).
   - `order-api` contiene `ACCOUNT_API_BASE_URL` y `CATALOG_API_BASE_URL` con los valores internos y conserva sus variables (RF-2, RF-3, RF-40).
   - `notifications-api` en Minikube contiene `ACCOUNT_API_BASE_URL`, `PUBLIC_STORE_BASE_URL` local, `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME`, `WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` y `WHATSAPP_ACCESS_TOKEN` por `secretKeyRef` a `app-secrets/whatsapp-access-token` (RF-4 a RF-11, RF-14, RF-16, RF-46).
   - `notifications-api` en Hostinger contiene las mismas variables con `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.cloud`, las sobrescrituras reales documentadas de `WHATSAPP_PHONE_NUMBER_ID` y plantilla, y conserva `SMTP_*`, `RABBITMQ_*`, `KAFKA_BOOTSTRAP_SERVERS`, `DATABASE_*`, `OTEL_*` y JVM (RF-7, RF-12, RF-13, RF-17, RF-41, RF-46).
   - El render de ambos entornos muestra `apps-ingress` permitiendo tráfico desde `apps` en `apps`, sin cambios en `platform-ingress` ni `observability` (RF-29 a RF-35).
   - No aparecen recursos nuevos de mensajería, Ingress, Terraform ni CI/CD (RF-36 a RF-38, RF-43).
3. Verificar los secretos: Minikube `app-secrets/whatsapp-access-token=REPLACE_ME`, Hostinger placeholder `REPLACE_ME`, `secrets.enc.yaml` con la clave cifrada y descifrado de verificación igual a `REPLACE_ME`; sin tokens reales en claro (RF-18 a RF-22).
4. Verificar que `docs/whatsapp-cloud-api.md` y la referencia en `docs/secrets.md` contienen los procedimientos y valores acordados (RF-23 a RF-28, RF-45, RF-46).
5. Con Minikube disponible: `make deploy` y confirmar que `notifications-api` arranca con las variables obligatorias y que `panel-api`, `order-api` y `notifications-api` renderizan con `make verify` en verde; el envío real por WhatsApp y el uso de token real quedan fuera de este corte (RF-50).

## Mapa RF → trabajo

| RF | Piezas del plan |
|---|---|
| RF-1 | §1 `ORDER_API_BASE_URL` en `panel-api-config`; §7 render |
| RF-2 | §1 `ACCOUNT_API_BASE_URL` en `order-api`; §7 render |
| RF-3 | §1 `CATALOG_API_BASE_URL` en `order-api`; §7 render |
| RF-4 | §2 `ACCOUNT_API_BASE_URL` en `notifications-api` base; §7 render |
| RF-5 | §2 `PUBLIC_STORE_BASE_URL` en base; §7 render |
| RF-6 | §2 parche Minikube `PUBLIC_STORE_BASE_URL` local; §7 render Minikube |
| RF-7 | §2 base con origen de Hostinger heredado; §7 render Hostinger |
| RF-8 | §2 `WHATSAPP_API_BASE_URL` base; §7 render |
| RF-9 | §2 `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME` base/Minikube; §7 render Minikube |
| RF-10 | §2 `WHATSAPP_TEMPLATE_NAME=order_placed` base/Minikube; §7 render Minikube |
| RF-11 | §2 `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` base/Minikube; §7 render Minikube |
| RF-12 | §2 parche Hostinger `WHATSAPP_PHONE_NUMBER_ID` real documentado; §7 render Hostinger |
| RF-13 | §2 parche Hostinger de plantilla solo si difiere; §7 render Hostinger |
| RF-14 | §2 `WHATSAPP_ACCESS_TOKEN` ← `app-secrets/whatsapp-access-token`; §3 secreto; §7 consistency |
| RF-15 | §1 y §2 declaración en base; §7 renders |
| RF-16 | §2 Minikube hereda base y sobrescribe `PUBLIC_STORE_BASE_URL`; §7 render Minikube |
| RF-17 | §2 Hostinger hereda base y sobrescribe WhatsApp documentado; §7 render Hostinger |
| RF-18 | §3 `app-secrets` Minikube `whatsapp-access-token=REPLACE_ME`; §7 verificación |
| RF-19 | §3 placeholder Hostinger `whatsapp-access-token=REPLACE_ME`; §7 consistency |
| RF-20 | §3 `secrets.enc.yaml` con placeholder cifrado SOPS; §7 verificación SOPS |
| RF-21 | §3 sin token real en claro; §7 `secret-hygiene.sh` |
| RF-22 | §3 procedimiento de operador; §4 `docs/whatsapp-cloud-api.md`; §7 verificación |
| RF-23 | §4 `docs/whatsapp-cloud-api.md` cuenta/aplicación Meta |
| RF-24 | §4 `docs/whatsapp-cloud-api.md` token de acceso |
| RF-25 | §4 `docs/whatsapp-cloud-api.md` valores y sobrescrituras |
| RF-26 | §4 `docs/whatsapp-cloud-api.md` SOPS y recifrado |
| RF-27 | §4 `docs/whatsapp-cloud-api.md` reinicio de pods |
| RF-28 | §4 referencia en `docs/secrets.md` |
| RF-29 | §5 `apps-ingress` cubre `order-api`→`account-api` 8080; §7 render |
| RF-30 | §5 `apps-ingress` cubre `order-api`→`catalog-api` 8080; §7 render |
| RF-31 | §5 `apps-ingress` cubre `notifications-api`→`account-api` 8080; §7 render |
| RF-32 | §5 `apps-ingress` cubre `panel-api`→`order-api` 8080; §7 render |
| RF-33 | §5 `apps-ingress` cubre `panel-api`→`account-api` 8080; §7 render |
| RF-34 | §5 no restringir flujos internos existentes; §7 render |
| RF-35 | §5 sin cambios en `platform`/`observability` ni tráfico fuera de `apps` |
| RF-36 | §6 conservación de topología RabbitMQ/Kafka; §7 render/diff |
| RF-37 | §6 no crear exchanges/colas/routing keys/topics; §7 diff |
| RF-38 | §6 no agregar Jobs de topología; §7 diff |
| RF-39 | §1 §6 conservación de variables de `panel-api` |
| RF-40 | §1 §6 conservación de variables de `order-api` |
| RF-41 | §2 §6 conservación de variables de `notifications-api` incluido SMTP |
| RF-42 | §6 conservación de variables y secretos del resto de servicios |
| RF-43 | §6 sin cambios de Ingress, DNS, TLS, Terraform ni CI/CD; §7 diff |
| RF-44 | §6 sin cambios de código de aplicaciones; §7 diff |
| RF-45 | §2 §4 SMTP existente sin variables nuevas para email; §7 render/docs |
| RF-46 | §2 variables obligatorias entregadas en ambos entornos; §4 docs; §7 render |
| RF-47 | §1 §6 sin configuración nueva para multimoneda/totales; §7 diff |
| RF-48 | §1 §6 sin configuración nueva para sesión/query params más allá de `ORDER_API_BASE_URL` |
| RF-49 | §6 sin configuración para el esquema/fila de `shop_specs`; §7 diff |
| RF-50 | §7 `make verify` completo |

## Criterios de verificación

- El render de Minikube y Hostinger muestra `panel-api` con `ORDER_API_BASE_URL=http://order-api.apps.svc.cluster.local:8080` y conserva sus variables previas.
- El render de ambos entornos muestra `order-api` con `ACCOUNT_API_BASE_URL=http://account-api.apps.svc.cluster.local:8080` y `CATALOG_API_BASE_URL=http://catalog-api.apps.svc.cluster.local:8080`, conservando sus variables previas.
- El render de Minikube muestra `notifications-api` con `ACCOUNT_API_BASE_URL`, `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.duckdns.org`, `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME`, `WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` y `WHATSAPP_ACCESS_TOKEN` por `secretKeyRef` a `app-secrets/whatsapp-access-token`.
- El render de Hostinger muestra `notifications-api` con las mismas variables, `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.cloud`, los valores reales documentados de `WHATSAPP_PHONE_NUMBER_ID` y plantilla, y conserva `SMTP_*`, `RABBITMQ_*`, `KAFKA_BOOTSTRAP_SERVERS`, `DATABASE_*`, `OTEL_*` y JVM.
- Los secretos muestran `whatsapp-access-token=REPLACE_ME` en Minikube y en el placeholder de Hostinger, y la clave cifrada con SOPS en `secrets.enc.yaml` sin tokens reales en claro.
- `docs/whatsapp-cloud-api.md` existe con cuenta/aplicación, token, valores y sobrescrituras, SOPS/recifrado y reinicio de pods; `docs/secrets.md` lo referencia; el envío por email reutiliza SMTP sin variables nuevas.
- El render de ambos entornos conserva `apps-ingress` permitiendo tráfico de `apps` en `apps` en `8080`, sin cambios en `platform-ingress`, `observability`, topología de mensajería, Ingress, Terraform ni CI/CD.
- `make verify` termina en verde.

## Notas

- La spec no tiene dudas abiertas; las decisiones resueltas (valores de desarrollo de WhatsApp, sobrescrituras de Hostinger y placeholder cifrado de `whatsapp-access-token`) quedan incorporadas a este plan.
- El token real de WhatsApp, el envío real por WhatsApp Cloud API, la elección WhatsApp/email, el esquema/fila de `shop_specs`, las multimonedas de `order-api` y la sesión/query params de `panel-api` pertenecen a los repositorios de aplicación o a la operación manual del operador, no a este corte de infraestructura.
- Las NetworkPolicy `apps-ingress` existentes ya permiten el tráfico interno requerido; este plan verifica esa cobertura y no crea reglas nuevas que puedan restringir flujos existentes o abrir tráfico fuera de `apps`.
