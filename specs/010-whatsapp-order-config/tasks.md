# Tasks 010 — Configuración, secretos y red para pedidos por WhatsApp

## Orden de ejecución

- [x] T1: Agregar `ORDER_API_BASE_URL` en la base de `panel-api`.
  - RFs: RF-1, RF-15, RF-39.
  - Archivo: `kubernetes/base/panel-api/deployment.yaml` (ConfigMap `panel-api-config`).
  - Done when: `kustomize build kubernetes/overlays/minikube` y `kustomize build kubernetes/overlays/hostinger` muestran `panel-api-config` con `ORDER_API_BASE_URL=http://order-api.apps.svc.cluster.local:8080` y conservan `ALLOWED_HOSTS`, `ACCOUNT_API_BASE_URL`, `CATALOG_API_BASE_URL` y `OTEL_*`.

- [x] T2: Agregar las URL internas de `account-api` y `catalog-api` en la base de `order-api`.
  - RFs: RF-2, RF-3, RF-15, RF-40.
  - Archivo: `kubernetes/base/order-api/deployment.yaml`.
  - Done when: el render de ambos overlays muestra `ACCOUNT_API_BASE_URL=http://account-api.apps.svc.cluster.local:8080` y `CATALOG_API_BASE_URL=http://catalog-api.apps.svc.cluster.local:8080` en `order-api`, con `DATABASE_*`, `RABBITMQ_*`, `KAFKA_BOOTSTRAP_SERVERS`, `OTEL_RESOURCE_ATTRIBUTES`, `JAVA_TOOL_OPTIONS`, `initContainers` y postura sin cambios.

- [x] T3: Agregar las variables nuevas de `notifications-api` en la base.
  - RFs: RF-4, RF-5, RF-7, RF-8, RF-9, RF-10, RF-11, RF-14, RF-15, RF-41, RF-45, RF-46.
  - Archivo: `kubernetes/base/notifications-api/deployment.yaml`.
  - Done when: el render base/overlays muestra en `notifications-api` `ACCOUNT_API_BASE_URL=http://account-api.apps.svc.cluster.local:8080`, `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.cloud`, `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME`, `WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` y `WHATSAPP_ACCESS_TOKEN` por `secretKeyRef` a `app-secrets/whatsapp-access-token`, conservando `SMTP_*`, `RABBITMQ_*`, `KAFKA_BOOTSTRAP_SERVERS`, `DATABASE_*`, `OTEL_*` y JVM.

- [x] T4: Sobrescribir `PUBLIC_STORE_BASE_URL` en el parche de Minikube para `notifications-api`.
  - RFs: RF-6, RF-16, RF-41.
  - Archivo: `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml`.
  - Done when: el render de Minikube muestra `notifications-api` con `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.duckdns.org`, hereda las variables `WHATSAPP_*` y `ACCOUNT_API_BASE_URL` de la base y conserva las sobrescrituras SMTP locales y la eliminación de `SMTP_USERNAME`/`SMTP_PASSWORD`.

- [x] T5: Agregar `whatsapp-access-token` al `app-secrets` de Minikube.
  - RFs: RF-18, RF-21.
  - Archivo: `kubernetes/overlays/minikube/resources/secrets.yaml`.
  - Done when: `app-secrets` de Minikube contiene `whatsapp-access-token: REPLACE_ME` y las demás claves quedan intactas; `./scripts/checks/secret-hygiene.sh` sigue en verde.

- [ ] T6: Agregar `whatsapp-access-token` al placeholder de Hostinger.
  - RFs: RF-19, RF-21, RF-14.
  - Archivo: `kubernetes/overlays/hostinger/secrets.placeholder.yaml`.
  - Done when: `app-secrets` del placeholder contiene `whatsapp-access-token: REPLACE_ME` y `make consistency` encuentra la clave referenciada por `notifications-api` sin errores.

- [x] T7: Cifrar con SOPS el placeholder de `whatsapp-access-token` en `secrets.enc.yaml`.
  - RFs: RF-20, RF-21, RF-22.
  - Archivo: `kubernetes/overlays/hostinger/secrets.enc.yaml`.
  - Done when: `sops -d kubernetes/overlays/hostinger/secrets.enc.yaml` muestra `app-secrets/whatsapp-access-token: REPLACE_ME` cifrado en el archivo (`ENC[`), las demás claves cifradas se conservan, `secrets.placeholder.yaml` queda restaurado con `git checkout --` y `git status --short` solo muestra los archivos previstos de este corte.

- [x] T8: Crear `docs/whatsapp-cloud-api.md` con cuenta, token, valores y contexto de envío.
  - RFs: RF-23, RF-24, RF-25, RF-45, RF-46.
  - Archivo: `docs/whatsapp-cloud-api.md`.
  - Done when: el documento describe la cuenta y aplicación de WhatsApp Cloud API en Meta, la obtención y uso del token sin pegar tokens reales, la tabla de valores de base/Minikube (`https://graph.facebook.com`, `order_placed`, `es_AR`, `REPLACE_ME`) y las sobrescrituras reales de Hostinger documentadas para `WHATSAPP_PHONE_NUMBER_ID` y plantilla, y aclara que `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` son obligatorias al arranque y que el email reutiliza el SMTP existente sin variables nuevas.

- [x] T9: Ampliar `docs/whatsapp-cloud-api.md` con SOPS, recifrado y reinicio de pods.
  - RFs: RF-22, RF-26, RF-27.
  - Archivo: `docs/whatsapp-cloud-api.md`.
  - Done when: el documento explica cómo reemplazar el token real en `app-secrets/whatsapp-access-token`, recifrar con SOPS usando `.sops.yaml` antes de un deploy real, y reiniciar/esperar los pods de `notifications-api` con verificación sin imprimir valores, remitiendo a `docs/hostinger-secrets.md`.

- [x] T10: Referenciar `docs/whatsapp-cloud-api.md` desde `docs/secrets.md`.
  - RFs: RF-28.
  - Archivo: `docs/secrets.md`.
  - Done when: `docs/secrets.md` incluye `whatsapp-access-token` en la lista de claves de `app-secrets` a reemplazar/cifrar y enlaza `docs/whatsapp-cloud-api.md`, conservando las referencias existentes de SMTP, imágenes y hostinger.

- [x] T11: Crear el parche de Hostinger de `notifications-api` y registrarlo en Kustomize.
  - RFs: RF-12, RF-13, RF-17.
  - Archivos: `kubernetes/overlays/hostinger/notifications-api-env-patch.yaml`, `kubernetes/overlays/hostinger/kustomization.yaml`.
  - Done when: el render de Hostinger muestra `notifications-api` con `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.cloud`, `WHATSAPP_PHONE_NUMBER_ID` con el valor real documentado en `docs/whatsapp-cloud-api.md` y `WHATSAPP_TEMPLATE_NAME`/`WHATSAPP_TEMPLATE_LANGUAGE` sobrescritos solo si difieren de `order_placed`/`es_AR`; las demás variables se heredan de la base y no se duplican manifiestos.

- [x] T12: Verificar la cobertura de red de las llamadas internas en `apps`.
  - RFs: RF-29, RF-30, RF-31, RF-32, RF-33, RF-34, RF-35.
  - Archivos a inspeccionar: `kubernetes/overlays/minikube/resources/network-policies.yaml`, `kubernetes/overlays/hostinger/network-policy.yaml`, `kubernetes/base/platform/network-policies.yaml`.
  - Done when: el render de ambos overlays muestra `apps-ingress` permitiendo ingreso desde el namespace `apps` hacia pods de `apps` en TCP `8080` (cubriendo `order-api`→`account-api`, `order-api`→`catalog-api`, `notifications-api`→`account-api`, `panel-api`→`order-api`, `panel-api`→`account-api`), sin cambios en `platform-ingress`, `observability` ni tráfico fuera de `apps`; no se requiere edición si ya está cubierto.

- [x] T13: Revisar la conservación de mensajería, variables previas, secretos, topología y aplicaciones.
  - RFs: RF-36, RF-37, RF-38, RF-39, RF-40, RF-41, RF-42, RF-43, RF-44, RF-47, RF-48, RF-49.
  - Archivos a inspeccionar: `git diff` del corte y manifiestos de `kubernetes/base/platform/`, Ingress, Terraform, `.github/` y parches previos de servicios.
  - Done when: no hay cambios en `rabbitmq-topology.yaml`, `kafka-topology.yaml`, `rabbitmq.yaml`, `kafka.yaml`, Jobs de topología, Ingress, DNS, TLS, Terraform, CI/CD ni código de aplicaciones; las variables y secretos previos permanecen intactos y no se agrega configuración para el esquema o fila de `shop_specs` (una fila por tienda con `id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null y `contact_method` not null con valor por defecto email y valores email/whatsapp), multimoneda de `order-api` ni sesión/query params de `panel-api`.

- [x] T14: Ejecutar la verificación completa y revisar el render final.
  - RFs: RF-50 y apoyo a todos los RF.
  - Comandos: `make verify`; inspección de `kustomize build kubernetes/overlays/minikube` y `kustomize build kubernetes/overlays/hostinger`; opcional `make deploy` si Minikube está disponible.
  - Done when: `make verify` termina en verde (validate, lint, policy, consistency), el render muestra en `panel-api`, `order-api` y `notifications-api` las variables y valores acordados en ambos entornos, los secretos y la documentación coinciden con la spec, y no hay material sensible en claro ni cambios de topología pública o mensajería.

## Notas

- El token real de WhatsApp y su recifrado en Hostinger son pasos manuales del operador documentados en `docs/whatsapp-cloud-api.md`; en este corte `secrets.enc.yaml` contiene el placeholder `REPLACE_ME` cifrado.
- Los valores reales de `WHATSAPP_PHONE_NUMBER_ID` y plantilla de Hostinger se toman de la tabla documentada en `docs/whatsapp-cloud-api.md`; no se inventan en el código ni en la documentación.
- Las llamadas internas en `apps` ya están permitidas por `apps-ingress`; la tarea T12 es de verificación y no debe introducir reglas que restrinjan flujos existentes.
