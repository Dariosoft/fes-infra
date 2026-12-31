# Spec 010 — Configuración, secretos y red para pedidos por WhatsApp

## Contexto y objetivo

El corte de pedidos por WhatsApp necesita que varios servicios se llamen entre sí y que `notifications-api` use la API de WhatsApp Cloud. La infraestructura todavía no entrega a `panel-api` la URL de `order-api`, a `order-api` las URL de `account-api` y `catalog-api`, ni a `notifications-api` la URL de `account-api`, el origen público de la tienda, la configuración de WhatsApp y su token. Esta especificación cubre la entrega de esas variables desde una definición común heredada por los overlays, la incorporación de `whatsapp-access-token` a `app-secrets` en Minikube, al placeholder de Hostinger y a `secrets.enc.yaml` cifrado con SOPS, la verificación de que las llamadas internas entre servicios en `apps` estén permitidas en sus puertos de servicio, y la documentación manual de la configuración de WhatsApp Cloud API en `docs/whatsapp-cloud-api.md`. No se crean objetos `Secret` nuevos, no se agregan topologías de mensajería, Jobs, Ingress, DNS, TLS, Terraform ni cambios de código de las aplicaciones.

Contexto correlacionado: `notifications-api` envía por WhatsApp Cloud API o por email según `shop_specs.contact_method`; si el método es email, usa el SMTP existente sin variables nuevas. Las variables `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` siguen siendo obligatorias al arranque de `notifications-api`; si faltan o son inválidas, el pod no inicia. `shop_specs` es una sola fila por tienda con columnas de valores fijos: `id`, `shop_id` (FK única), `whatsapp_phone` (nullable), `contact_email` (not null), `contact_method` (not null, por defecto email, valores email/whatsapp), sin `label`, `value`, `type`, `description`, `extras` ni metadatos; la fila se crea al crear la tienda y se siembra para las tiendas existentes con el email del propietario, `contact_method` email y `whatsapp_phone` null. `order-api` admite pedidos con ítems de varias monedas y totales por moneda sin cambios de configuración de infraestructura. `panel-api` resuelve sesión y reenvía query params sin cambios nuevos de infraestructura más allá de `ORDER_API_BASE_URL`. No se agrega topología nueva de Kafka/RabbitMQ, Ingress, Terraform ni CI/CD.

## Usuarios / actores

- Operador de infraestructura que despliega Minikube o Hostinger.
- `panel-api`, que consume la URL interna de `order-api` y resuelve sesión y query params.
- `order-api`, que consume las URL internas de `account-api` y `catalog-api` y admite pedidos con ítems de varias monedas y totales por moneda.
- `notifications-api`, que consume la URL interna de `account-api`, el origen público de la tienda y la configuración y el token de WhatsApp Cloud API, y elige WhatsApp o email según `shop_specs.contact_method`.
- `account-api`, como destino de las llamadas internas de `order-api` y `notifications-api`.
- `catalog-api`, como destino de las llamadas internas de `order-api`.
- Responsable de seguridad que mantiene el token de WhatsApp fuera de texto claro y acota la conectividad.
- Operador que administra la cuenta de WhatsApp Cloud API, sus plantillas y los secretos cifrados.

## Historias de usuario

- H1: Como operador quiero que `panel-api` reciba la URL interna de `order-api` en ambos entornos para que pueda consultar pedidos sin configuración manual adicional.
- H2: Como `order-api` quiero recibir las URL internas de `account-api` y `catalog-api` para consultar cuentas y catálogo durante los pedidos por WhatsApp.
- H3: Como `notifications-api` quiero recibir la URL interna de `account-api` para resolver datos de cuenta al notificar.
- H4: Como `notifications-api` quiero recibir el origen público de la tienda que corresponda a cada entorno para construir enlaces públicos de la tienda.
- H5: Como `notifications-api` quiero recibir la configuración de WhatsApp Cloud API y el token desde `app-secrets` para enviar notificaciones sin valores incrustados en el código.
- H6: Como responsable de seguridad quiero que el token de WhatsApp viva en `app-secrets`, con placeholder `REPLACE_ME` en Minikube y Hostinger y cifrado con SOPS, sin texto claro en el repositorio.
- H7: Como operador quiero una guía manual en `docs/whatsapp-cloud-api.md` con los valores de WhatsApp Cloud API, la actualización del secreto con SOPS y el reinicio de pods.
- H8: Como operador quiero que las llamadas internas entre servicios en `apps` estén permitidas en sus puertos de servicio sin abrir tráfico fuera del namespace.
- H9: Como operador quiero conservar sin cambios la topología de mensajería existente, las variables previas de los servicios, la configuración pública y los pipelines.
- H10: Como `notifications-api` quiero que el envío por email siga usando el SMTP existente sin variables nuevas, de modo que la elección entre WhatsApp y email no amplíe la configuración de infraestructura.

## Requisitos funcionales (criterios de aceptación en EARS)

- RF-1: EL SISTEMA entregará a `panel-api` la variable `ORDER_API_BASE_URL` con el valor `http://order-api.apps.svc.cluster.local:8080`.
- RF-2: EL SISTEMA entregará a `order-api` la variable `ACCOUNT_API_BASE_URL` con el valor `http://account-api.apps.svc.cluster.local:8080`.
- RF-3: EL SISTEMA entregará a `order-api` la variable `CATALOG_API_BASE_URL` con el valor `http://catalog-api.apps.svc.cluster.local:8080`.
- RF-4: EL SISTEMA entregará a `notifications-api` la variable `ACCOUNT_API_BASE_URL` con el valor `http://account-api.apps.svc.cluster.local:8080`.
- RF-5: EL SISTEMA entregará a `notifications-api` la variable `PUBLIC_STORE_BASE_URL`.
- RF-6: DONDE el entorno sea Minikube, EL SISTEMA entregará a `notifications-api` la variable `PUBLIC_STORE_BASE_URL` con el valor `https://market.friendly-e-shop.duckdns.org`.
- RF-7: DONDE el entorno sea Hostinger, EL SISTEMA entregará a `notifications-api` la variable `PUBLIC_STORE_BASE_URL` con el valor `https://market.friendly-e-shop.cloud`.
- RF-8: EL SISTEMA entregará a `notifications-api` la variable `WHATSAPP_API_BASE_URL` con el valor por defecto `https://graph.facebook.com`.
- RF-9: DONDE el entorno sea la base común o Minikube, EL SISTEMA entregará a `notifications-api` la variable `WHATSAPP_PHONE_NUMBER_ID` con el valor de desarrollo `REPLACE_ME`.
- RF-10: DONDE el entorno sea la base común o Minikube, EL SISTEMA entregará a `notifications-api` la variable `WHATSAPP_TEMPLATE_NAME` con el valor de desarrollo `order_placed`.
- RF-11: DONDE el entorno sea la base común o Minikube, EL SISTEMA entregará a `notifications-api` la variable `WHATSAPP_TEMPLATE_LANGUAGE` con el valor de desarrollo `es_AR`.
- RF-12: DONDE el entorno sea Hostinger, EL SISTEMA sobrescribirá `WHATSAPP_PHONE_NUMBER_ID` con el valor real documentado en `docs/whatsapp-cloud-api.md`.
- RF-13: DONDE el entorno sea Hostinger y los valores reales de `WHATSAPP_TEMPLATE_NAME` o `WHATSAPP_TEMPLATE_LANGUAGE` difieran de los de base, EL SISTEMA los sobrescribirá con los valores reales documentados en `docs/whatsapp-cloud-api.md`.
- RF-14: EL SISTEMA obtendrá la variable `WHATSAPP_ACCESS_TOKEN` de `notifications-api` desde la clave `whatsapp-access-token` de `app-secrets`.
- RF-15: EL SISTEMA declarará las variables nuevas de `panel-api`, `order-api` y `notifications-api` en la definición base común para que los overlays las hereden.
- RF-16: DONDE el entorno sea Minikube, EL SISTEMA heredará de la base las variables nuevas y solo sobrescribirá `PUBLIC_STORE_BASE_URL` con el origen local, sin duplicar manifiestos completos.
- RF-17: DONDE el entorno sea Hostinger, EL SISTEMA heredará de la base las variables nuevas y solo sobrescribirá `PUBLIC_STORE_BASE_URL` si su origen difiere, `WHATSAPP_PHONE_NUMBER_ID` y los valores de plantilla que difieran, sin duplicar manifiestos completos.
- RF-18: EL SISTEMA incluirá la clave `whatsapp-access-token` en `app-secrets` de Minikube con el placeholder `REPLACE_ME`.
- RF-19: EL SISTEMA incluirá la clave `whatsapp-access-token` con valor `REPLACE_ME` en el placeholder de secretos de Hostinger.
- RF-20: EL SISTEMA incluirá la clave `whatsapp-access-token` en `kubernetes/overlays/hostinger/secrets.enc.yaml` cifrada con SOPS, conteniendo el placeholder `REPLACE_ME` cifrado.
- RF-21: EL SISTEMA no escribirá tokens reales de WhatsApp Cloud API en texto claro en el repositorio.
- RF-22: SI falta el token real de WhatsApp en Hostinger, ENTONCES EL SISTEMA no inventará valores y el operador deberá reemplazarlo, recifrarlo y aplicarlo según `docs/whatsapp-cloud-api.md` antes de un deploy real.
- RF-23: EL SISTEMA incluirá en `docs/whatsapp-cloud-api.md` la configuración manual de la cuenta y aplicación de WhatsApp Cloud API.
- RF-24: EL SISTEMA documentará en `docs/whatsapp-cloud-api.md` cómo obtener y usar el token de acceso de WhatsApp Cloud API.
- RF-25: EL SISTEMA documentará en `docs/whatsapp-cloud-api.md` los valores manuales de `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_TEMPLATE_NAME` y `WHATSAPP_TEMPLATE_LANGUAGE`, sus valores de desarrollo y las sobrescrituras de Hostinger.
- RF-26: EL SISTEMA documentará en `docs/whatsapp-cloud-api.md` la actualización de `app-secrets/whatsapp-access-token` mediante SOPS y su recifrado antes de un deploy real.
- RF-27: EL SISTEMA documentará en `docs/whatsapp-cloud-api.md` el reinicio de los pods de `notifications-api` tras actualizar el secreto.
- RF-28: EL SISTEMA referenciará `docs/whatsapp-cloud-api.md` desde `docs/secrets.md`.
- RF-29: EL SISTEMA permitirá en el namespace `apps` el tráfico de `order-api` hacia `account-api` en el puerto de servicio `8080`.
- RF-30: EL SISTEMA permitirá en el namespace `apps` el tráfico de `order-api` hacia `catalog-api` en el puerto de servicio `8080`.
- RF-31: EL SISTEMA permitirá en el namespace `apps` el tráfico de `notifications-api` hacia `account-api` en el puerto de servicio `8080`.
- RF-32: EL SISTEMA permitirá en el namespace `apps` el tráfico de `panel-api` hacia `order-api` en el puerto de servicio `8080`.
- RF-33: EL SISTEMA permitirá en el namespace `apps` el tráfico de `panel-api` hacia `account-api` en el puerto de servicio `8080`.
- RF-34: EL SISTEMA conservará sin cambios los demás flujos internos ya permitidos en el namespace `apps`.
- RF-35: EL SISTEMA no abrirá tráfico nuevo fuera del namespace `apps` ni cambiará las políticas de red de `platform` u `observability`.
- RF-36: EL SISTEMA conservará sin cambios la topología existente `orders.events`, `seller.notify`, `stock.reserve`, `stock.release` y `order.stock-results`.
- RF-37: EL SISTEMA no creará exchanges, colas, routing keys ni topics nuevos.
- RF-38: EL SISTEMA no agregará Jobs de topología nuevos.
- RF-39: EL SISTEMA conservará sin cambios las variables existentes de `panel-api`.
- RF-40: EL SISTEMA conservará sin cambios las variables existentes de `order-api`.
- RF-41: EL SISTEMA conservará sin cambios las variables existentes de `notifications-api`, incluidas la configuración SMTP, de base de datos, RabbitMQ, Kafka, telemetría y JVM.
- RF-42: EL SISTEMA conservará sin cambios las variables y secretos existentes del resto de los servicios.
- RF-43: EL SISTEMA no modificará Ingress, DNS, TLS, Terraform ni los pipelines de CI/CD.
- RF-44: EL SISTEMA no requerirá cambios de código en ninguna aplicación.
- RF-45: EL SISTEMA no agregará variables de entorno nuevas para el envío por email de `notifications-api`, que reutiliza el SMTP existente cuando `shop_specs.contact_method` es email.
- RF-46: EL SISTEMA entregará en ambos entornos las variables `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` que `notifications-api` exige al arranque, de modo que el pod inicie con configuración válida.
- RF-47: EL SISTEMA no agregará configuración de infraestructura nueva para que `order-api` admita pedidos con ítems de varias monedas y totales por moneda.
- RF-48: EL SISTEMA no agregará configuración de infraestructura nueva para que `panel-api` resuelva sesión y reenvíe query params más allá de `ORDER_API_BASE_URL`.
- RF-49: EL SISTEMA no agregará configuración de infraestructura para el esquema de `shop_specs` (una fila por tienda con `id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null y `contact_method` not null con valor por defecto email y valores email/whatsapp) ni para su creación y siembra inicial.
- RF-50: EL SISTEMA mantendrá en verde la validación, el lint, las políticas y la comprobación de coherencia con `make verify`.

## Requisitos no funcionales

- Paridad base/overlay: las variables nuevas comunes se definen una sola vez en la base común y cada overlay solo aplica las diferencias de entorno (`PUBLIC_STORE_BASE_URL` local en Minikube y, en Hostinger, los valores reales de WhatsApp que cambien), sin duplicar manifiestos completos.
- Confidencialidad: el token de WhatsApp nunca aparece en texto claro en el repositorio; en Minikube y en el placeholder de Hostinger es `REPLACE_ME`, en `secrets.enc.yaml` viaja cifrado con SOPS y el operador reemplaza el valor real y recifra antes de un deploy real.
- Conectividad acotada: las llamadas entre servicios involucradas se permiten dentro del namespace `apps` en el puerto de servicio `8080`, sin exponer tráfico nuevo fuera del namespace ni cambiar políticas de otras capas.
- Arranque válido: `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` están presentes y son válidas en ambos entornos para que `notifications-api` inicie; el envío por email reutiliza el SMTP existente sin variables nuevas.
- Conservación: no se alteran la topología de mensajería existente, las variables previas de los servicios, los secretos existentes ni la configuración pública.
- Conservación de aplicaciones: no se modifica código ni contratos internos de las aplicaciones; la infraestructura solo entrega configuración, secretos, red y documentación operativa. Quedan fuera de la infraestructura el esquema y la fila por tienda de `shop_specs`, los totales por moneda y la sesión/query params de `panel-api`.
- Sin cambios de topología pública ni entrega continua: no se tocan Ingress, DNS, TLS, Terraform ni CI/CD.
- Documentación operativa: `docs/whatsapp-cloud-api.md` permite al operador obtener los valores manuales, actualizar el secreto cifrado y reiniciar los pods afectados, y `docs/secrets.md` lo referencia.
- Calidad: la renderización de ambos entornos y las comprobaciones existentes deben permanecer en verde con `make verify`.

## Casos límite

- Hostinger sin token real de WhatsApp: el placeholder y `secrets.enc.yaml` conservan `REPLACE_ME` cifrado y el operador debe reemplazar el valor real, recifrarlo y aplicarlo según `docs/whatsapp-cloud-api.md` antes de un deploy real; no se inventan valores.
- `secrets.enc.yaml` desactualizado o sin la clave `whatsapp-access-token`: el operador debe cifrar y aplicar el secreto actualizado antes de reiniciar los pods.
- Secreto actualizado con `notifications-api` ya corriendo: los pods no releen `WHATSAPP_ACCESS_TOKEN` hasta que se reinician, como se documenta en `docs/whatsapp-cloud-api.md`.
- Placeholder local de `whatsapp-access-token` en Minikube: es `REPLACE_ME`, exclusivo de desarrollo local y no debe reutilizarse fuera del clúster ni tratarse como token real.
- Valores de plantilla o número reales en Hostinger: `WHATSAPP_PHONE_NUMBER_ID` y, si cambian, `WHATSAPP_TEMPLATE_NAME`/`WHATSAPP_TEMPLATE_LANGUAGE` se toman de los valores reales documentados en `docs/whatsapp-cloud-api.md`; si no están confirmados no se inventan.
- Diferencias de origen público entre entornos: Minikube apunta a `https://market.friendly-e-shop.duckdns.org` y Hostinger a `https://market.friendly-e-shop.cloud`; el overlay no duplica el resto de la configuración.
- `WHATSAPP_API_BASE_URL` sin sobrescritura explícita: se mantiene el valor por defecto `https://graph.facebook.com` en ambos entornos.
- `notifications-api` con variables obligatorias ausentes o inválidas: el pod no inicia; la configuración de base y de ambos overlays garantiza `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` válidas.
- `shop_specs.contact_method` igual a email: `notifications-api` usa el SMTP existente (`SMTP_*`) y no requiere variables de entorno nuevas; con WhatsApp usa la configuración `WHATSAPP_*`.
- Fila única de `shop_specs` creada al crear tienda con el email del propietario en `contact_email`, `contact_method` email y `whatsapp_phone` null, y sembrada para las tiendas existentes con owner email, `contact_method` email y `whatsapp_phone` null: es responsabilidad de las aplicaciones; la infraestructura no altera el esquema ni siembra la fila.
- Pedidos con ítems de varias monedas y totales por moneda en `order-api`: no cambia variables, secretos ni red de infraestructura.
- Sesión y reenvío de query params de `panel-api`: no agrega configuración de infraestructura nueva más allá de `ORDER_API_BASE_URL`.
- Servicios creados en cualquier orden: las llamadas internas entre `panel-api`, `order-api`, `account-api` y `catalog-api` están permitidas en el namespace `apps` sin depender del orden de arranque.
- Flujo interno existente no listado en el contrato: cualquier conectividad previa dentro de `apps` debe seguir funcionando; no se restringe de forma implícita.
- Topología de mensajería: no se agregan exchanges, colas, routing keys, topics ni Jobs; cualquier solicitud en ese sentido queda fuera de este corte.
- Nuevas variables añadidas a un servicio: las variables previas del servicio se conservan intactas al incorporar las nuevas.

## Fuera de alcance

- Implementar endpoints, lógica de pedidos por WhatsApp, envío real por WhatsApp Cloud API, plantillas o cambios de código en `fes-account-api`, `fes-order-api`, `fes-catalog-api`, `fes-notifications-api`, `fes-panel-api`, `fes-client-web` o `fes-panel-web`.
- Implementar en `notifications-api` la elección entre WhatsApp y email, el envío por WhatsApp, el uso de plantillas, el envío SMTP de email de pedidos o el manejo de `shop_specs`.
- Implementar en `order-api` pedidos con ítems de varias monedas o totales por moneda; solo se documenta que no cambia la configuración de infraestructura.
- Implementar en `panel-api` la resolución de sesión o el reenvío de query params; solo se entrega `ORDER_API_BASE_URL`.
- Crear el esquema de `shop_specs` o su fila inicial y siembra (`id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null, `contact_method` not null con valor por defecto email y valores email/whatsapp; una fila por tienda creada con el email del propietario, `contact_method` email y `whatsapp_phone` null, y sembrada para las tiendas existentes).
- Crear exchanges, colas, routing keys, topics o Jobs de topología nuevos, o modificar los existentes.
- Implementar pantallas, plantillas de WhatsApp, envío real de mensajes o integración de la aplicación con Meta.
- Modificar Ingress, DNS, TLS, certificados, Terraform o pipelines de CI/CD.
- Cambiar la topología pública, la exposición de servicios o las políticas de red de `platform` y `observability`.
- Escribir tokens reales de WhatsApp en texto claro en el repositorio, en el placeholder de Hostinger o en documentación.
- Crear objetos `Secret` nuevos o modificar claves existentes distintas de agregar `whatsapp-access-token`.
- Modificar las variables previas de `panel-api`, `order-api` o `notifications-api` ni las de otros servicios.

## Decisiones resueltas

- Valores de WhatsApp en base/Minikube: `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, `WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` y `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME`. Hostinger sobrescribe `WHATSAPP_PHONE_NUMBER_ID` y la plantilla si cambian, con los valores reales documentados en `docs/whatsapp-cloud-api.md`.
- Secreto `whatsapp-access-token`: se agrega la clave con placeholder `REPLACE_ME` en `app-secrets` de Minikube y en el placeholder de Hostinger; en `secrets.enc.yaml` se cifra el placeholder con SOPS. El operador reemplaza el token real y recifra antes de un deploy real, según `docs/whatsapp-cloud-api.md`.
- `notifications-api` envía por WhatsApp Cloud API o por email según `shop_specs.contact_method`; el envío por email reutiliza el SMTP existente sin variables nuevas. Las variables `WHATSAPP_*`, `ACCOUNT_API_BASE_URL` y `PUBLIC_STORE_BASE_URL` siguen siendo obligatorias al arranque y su ausencia o invalidez impide que el pod inicie.
- `shop_specs` es una sola fila por tienda con columnas de valores fijos (`id`, `shop_id` FK única, `whatsapp_phone` nullable, `contact_email` not null y `contact_method` not null con valor por defecto email y valores email/whatsapp); no tiene `label`, `value`, `type`, `description`, `extras` ni metadatos, se crea al crear la tienda con el email del propietario, `contact_method` email y `whatsapp_phone` null, y se siembra para las tiendas existentes con owner email, `contact_method` email y `whatsapp_phone` null; la infraestructura no modifica este esquema.
- `order-api` admite pedidos con ítems de varias monedas y totales por moneda sin cambios de configuración de infraestructura; `panel-api` resuelve sesión y reenvía query params sin cambios nuevos de infraestructura más allá de `ORDER_API_BASE_URL`.
- No se agrega topología nueva de Kafka/RabbitMQ, Ingress, Terraform ni CI/CD; las llamadas internas en `apps` ya están permitidas por las políticas de red existentes en el puerto `8080` y se conservan sin abrir tráfico fuera del namespace.

## Criterios de finalización

- La configuración renderizada de `panel-api` en Minikube y Hostinger contiene `ORDER_API_BASE_URL=http://order-api.apps.svc.cluster.local:8080` y conserva sus variables previas.
- La configuración renderizada de `order-api` en Minikube y Hostinger contiene `ACCOUNT_API_BASE_URL=http://account-api.apps.svc.cluster.local:8080` y `CATALOG_API_BASE_URL=http://catalog-api.apps.svc.cluster.local:8080`, y conserva sus variables previas.
- La configuración renderizada de `notifications-api` en Minikube contiene `ACCOUNT_API_BASE_URL=http://account-api.apps.svc.cluster.local:8080`, `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.duckdns.org`, `WHATSAPP_API_BASE_URL=https://graph.facebook.com`, `WHATSAPP_PHONE_NUMBER_ID=REPLACE_ME`, `WHATSAPP_TEMPLATE_NAME=order_placed`, `WHATSAPP_TEMPLATE_LANGUAGE=es_AR` y `WHATSAPP_ACCESS_TOKEN` referenciando `app-secrets/whatsapp-access-token`, y conserva sus variables previas.
- La configuración renderizada de `notifications-api` en Hostinger contiene las mismas variables nuevas con `PUBLIC_STORE_BASE_URL=https://market.friendly-e-shop.cloud` y las sobrescrituras reales de `WHATSAPP_PHONE_NUMBER_ID` y plantilla documentadas en `docs/whatsapp-cloud-api.md`, y conserva sus variables previas.
- `app-secrets` de Minikube contiene `whatsapp-access-token` con `REPLACE_ME`; el placeholder de Hostinger contiene la clave con `REPLACE_ME`; `secrets.enc.yaml` contiene la clave cifrada con SOPS con el placeholder cifrado y no hay tokens reales en texto claro en el repositorio.
- `docs/whatsapp-cloud-api.md` documenta la cuenta y aplicación de WhatsApp Cloud API, el token de acceso, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_TEMPLATE_NAME`, `WHATSAPP_TEMPLATE_LANGUAGE`, los valores de desarrollo y las sobrescrituras de Hostinger, la actualización de `app-secrets/whatsapp-access-token` con SOPS, el recifrado antes de un deploy real y el reinicio de pods de `notifications-api`, y `docs/secrets.md` lo referencia.
- El render de ambos entornos permite el tráfico en `apps` para `order-api`→`account-api`, `order-api`→`catalog-api`, `notifications-api`→`account-api`, `panel-api`→`order-api` y `panel-api`→`account-api` en el puerto `8080`, conserva los flujos internos existentes y no abre tráfico nuevo fuera de `apps`.
- La topología `orders.events`, `seller.notify`, `stock.reserve`, `stock.release` y `order.stock-results` permanece sin cambios y no se agregan exchanges, colas, routing keys, topics ni Jobs.
- Las variables existentes de los servicios, los secretos existentes distintos de `whatsapp-access-token`, Ingress, DNS, TLS, Terraform, CI/CD y el código de las aplicaciones permanecen sin cambios; el envío por email usa el SMTP existente sin variables nuevas.
- `make verify` termina en verde en ambos entornos.
- Todos los RF quedan verificados sobre la configuración renderizada, los secretos y la documentación de cada entorno.

## Dudas abiertas

Ninguna.
