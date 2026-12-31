# UML 010 — Configuración, secretos y red para pedidos por WhatsApp

Este documento describe el desarrollo planificado en el repositorio `infra` para la spec 010. El flujo principal muestra cómo se preparan los valores y secretos de WhatsApp, cómo se renderizan la base y los overlays, cómo arranca `notifications-api` con sus variables obligatorias y cómo elige el canal de notificación (WhatsApp Cloud API o SMTP existente) sin agregar variables nuevas para email. El diagrama de estructura resume las piezas de Kustomize, secretos, red y documentación que participan en este corte.

## Flujo principal: secretos, render y arranque de notificaciones

```mermaid
sequenceDiagram
    actor Operador
    participant SOPS as SOPS + age
    participant Repo as infra (git)
    participant Kustomize as Kustomize (base + overlays)
    participant K8s as Kubernetes / namespace apps
    participant Secret as app-secrets
    participant Notif as notifications-api
    participant Specs as shop_specs (PostgreSQL)
    participant Meta as WhatsApp Cloud API
    participant SMTP as SMTP existente (Brevo / Mailpit)

    Operador->>Repo: Editar docs/whatsapp-cloud-api.md con valores reales de Hostinger
    Operador->>Repo: Agregar whatsapp-access-token=REPLACE_ME en<br/>overlays/minikube/resources/secrets.yaml y<br/>overlays/hostinger/secrets.placeholder.yaml
    Repo->>SOPS: Copiar placeholder temporal y cifrar<br/>(AGE_RECIPIENT ./scripts/secrets/encrypt.sh)
    SOPS-->>Repo: kubernetes/overlays/hostinger/secrets.enc.yaml<br/>con whatsapp-access-token cifrado (REPLACE_ME)
    Operador-->>Repo: Restaurar placeholder y commitear solo secrets.enc.yaml

    Note over Operador,Secret: Antes de un deploy real en Hostinger
    Operador->>Repo: Copiar prod/hostinger/secrets.placeholder.yaml con token real<br/>y reemplazar whatsapp-access-token
    Repo->>SOPS: Recifrar secrets.enc.yaml
    SOPS-->>Repo: Token real cifrado (nunca en claro en git)
    Operador->>K8s: kubectl apply de secrets.enc.yaml descifrado

    Kustomize->>Repo: Leer kubernetes/base/panel-api, order-api y notifications-api
    Kustomize->>Repo: Leer overlays/minikube (PUBLIC_STORE_BASE_URL local)<br/>y overlays/hostinger (WHATSAPP_PHONE_NUMBER_ID y plantilla reales)
    Kustomize-->>K8s: Deployments/ConfigMaps renderizados con variables nuevas
    K8s->>Secret: Crear app-secrets con whatsapp-access-token (REPLACE_ME o real)
    K8s->>Notif: Arrancar pod con env obligatorias:<br/>ACCOUNT_API_BASE_URL, PUBLIC_STORE_BASE_URL,<br/>WHATSAPP_API_BASE_URL, WHATSAPP_PHONE_NUMBER_ID,<br/>WHATSAPP_TEMPLATE_NAME, WHATSAPP_TEMPLATE_LANGUAGE<br/>y WHATSAPP_ACCESS_TOKEN por secretKeyRef
    alt Falta o es inválida una variable obligatoria
        Notif-->>K8s: El pod no inicia
    else Configuración válida
        Notif->>Notif: Iniciar con initContainers de topología existentes
    end

    Note over Notif,Specs: Envío de notificación de pedido
    Notif->>Specs: Leer contact_method de la fila única de la tienda
    alt contact_method = whatsapp
        Notif->>Meta: POST WHATSAPP_API_BASE_URL con token y plantilla<br/>(WHATSAPP_PHONE_NUMBER_ID, WHATSAPP_TEMPLATE_NAME,<br/>WHATSAPP_TEMPLATE_LANGUAGE)
    else contact_method = email
        Notif->>SMTP: Enviar email con SMTP_* existente<br/>(sin variables nuevas)
    end
```

## Estructura de la configuración, secretos, red y documentos

```mermaid
flowchart TB
    subgraph Repo["infra (Kustomize)"]
        BasePanel["kubernetes/base/panel-api/deployment.yaml<br/>ConfigMap panel-api-config<br/>ORDER_API_BASE_URL=http://order-api.apps.svc.cluster.local:8080"]
        BaseOrder["kubernetes/base/order-api/deployment.yaml<br/>ACCOUNT_API_BASE_URL=http://account-api.apps.svc.cluster.local:8080<br/>CATALOG_API_BASE_URL=http://catalog-api.apps.svc.cluster.local:8080"]
        BaseNotif["kubernetes/base/notifications-api/deployment.yaml<br/>ACCOUNT_API_BASE_URL<br/>PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.cloud<br/>WHATSAPP_API_BASE_URL=https://graph.facebook.com<br/>WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME<br/>WHATSAPP_TEMPLATE_NAME=order_placed<br/>WHATSAPP_TEMPLATE_LANGUAGE=es_AR<br/>WHATSAPP_ACCESS_TOKEN -> app-secrets/whatsapp-access-token"]

        MiniPatch["overlays/minikube/patches/notifications-api/env-patch.yaml<br/>PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.duckdns.org"]
        HostPatch["overlays/hostinger/notifications-api-env-patch.yaml<br/>WHATSAPP_PHONE_NUMBER_ID real documentado<br/>plantilla real si difiere"]

        MiniSecret["overlays/minikube/resources/secrets.yaml<br/>app-secrets.whatsapp-access-token=REPLACE_ME"]
        HostPlaceholder["overlays/hostinger/secrets.placeholder.yaml<br/>app-secrets.whatsapp-access-token=REPLACE_ME"]
        HostEnc["overlays/hostinger/secrets.enc.yaml<br/>whatsapp-access-token cifrado SOPS (REPLACE_ME)"]

        Network["apps-ingress (Minikube y Hostinger)<br/>permite tráfico desde namespace apps en TCP 8080<br/>sin cambios en platform/observability"]

        Docs["docs/whatsapp-cloud-api.md<br/>cuenta, token, valores, SOPS, reinicio<br/>docs/secrets.md lo referencia"]
    end

    BasePanel --> Kustomize
    BaseOrder --> Kustomize
    BaseNotif --> Kustomize
    MiniPatch --> Kustomize
    HostPatch --> Kustomize
    Kustomize --> Minikube["Minikube: panel-api, order-api, notifications-api"]
    Kustomize --> Hostinger["Hostinger: panel-api, order-api, notifications-api"]

    MiniSecret --> K8sSecret["app-secrets en apps"]
    HostPlaceholder --> K8sSecret
    HostEnc --> SOPSEnc["SOPS/age"] --> K8sSecret
    K8sSecret --> NotifBase["notifications-api (WHATSAPP_ACCESS_TOKEN)"]

    Network --> Flows["order-api -> account-api/catalog-api<br/>notifications-api -> account-api<br/>panel-api -> order-api/account-api<br/>dentro de apps:8080"]

    Docs --> Operador["Operador: valores reales y recifrado antes de deploy"]
    SOPSEnc --> Operador
```

## Relación entre actores y configuración

- `panel-api` consume solo `ORDER_API_BASE_URL` de esta entrega; la sesión y el reenvío de query params no agregan configuración de infraestructura.
- `order-api` recibe `ACCOUNT_API_BASE_URL` y `CATALOG_API_BASE_URL`; los pedidos con ítems de varias monedas y totales por moneda no cambian la infraestructura.
- `notifications-api` recibe las variables obligatorias al arranque y el token por `secretKeyRef` a `app-secrets/whatsapp-access-token`. Si `shop_specs.contact_method` es email, usa el SMTP existente sin variables nuevas; si es whatsapp, usa la configuración `WHATSAPP_*`.
- `shop_specs` conserva su esquema de una fila por tienda con columnas de valores fijos (`id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null, `contact_method` not null con valor por defecto email y valores email/whatsapp), sin `label`, `value`, `type`, `description`, `extras` ni metadatos; la fila se crea con la tienda y se siembra para tiendas existentes con owner email, `contact_method` email y `whatsapp_phone` null; la infraestructura no la modifica.
- `apps-ingress` en ambos overlays permite el tráfico interno entre servicios de `apps` en `8080`; no se agregan puertos, políticas de `platform`/`observability`, Ingress, TLS, Terraform ni CI/CD.
- No se agregan recursos de topología Kafka/RabbitMQ, exchanges, colas, routing keys, topics ni Jobs; la mensajería existente permanece sin cambios.
