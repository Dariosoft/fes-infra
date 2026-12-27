# Spec 009 — Conexión asíncrona de account-api con notifications-api para correos de cuenta

## Contexto y objetivo

El registro manual, la verificación de email y la recuperación de contraseña necesitan que `account-api` envíe correos de cuenta a través de `notifications-api`. Por decisión confirmada, ese envío es asíncrono con RabbitMQ y outbox transaccional en `account-api`, no por HTTP. Hasta ahora la infraestructura no entrega a `account-api` las variables de RabbitMQ ni declara la topología de correo de cuenta, y `account-api` no espera a la topología antes de arrancar. Esta especificación cubre la entrega de las variables RabbitMQ existentes a `account-api` en Minikube y Hostinger, la declaración idempotente de la topología `accounts`/`account.email` en la base común y la espera del Job de topología antes del contenedor principal de `account-api`, sin secretos nuevos y sin tocar la configuración SMTP existente ni el código de las aplicaciones. `NOTIFICATIONS_API_BASE_URL` deja de ser un requisito para `account-api` en este corte.

## Usuarios / actores

- Operador de infraestructura que despliega Minikube o Hostinger.
- `account-api`, que publica mensajes de correo de cuenta desde su outbox transaccional hacia RabbitMQ.
- `notifications-api`, que consume los mensajes de correo de cuenta y sigue enviando correo con su configuración RabbitMQ y SMTP existente.
- RabbitMQ, como broker que retiene y enruta los mensajes de correo de cuenta.
- Responsable de seguridad que mantiene la configuración sin secretos nuevos ni accesos de red adicionales.

## Historias de usuario

- H1: Como operador quiero que `account-api` reciba las variables RabbitMQ existentes en ambos entornos para que pueda publicar correos de cuenta sin configuración manual dentro del clúster y sin depender de `NOTIFICATIONS_API_BASE_URL`.
- H2: Como `account-api` quiero disponer de la topología `accounts`/`account.email` y de las variables RabbitMQ para publicar solicitudes de correo de verificación y recuperación de forma asíncrona desde mi outbox transaccional.
- H3: Como `notifications-api` quiero consumir la cola `account.email` y conservar mi configuración RabbitMQ y SMTP existente para enviar los correos de cuenta sin secretos nuevos.
- H4: Como operador quiero que la topología `accounts`/`account.email` se declare de forma idempotente y común a Minikube y Hostinger para que ambos entornos se comporten igual.
- H5: Como operador quiero que `account-api` espere a que exista y complete el Job `rabbitmq-topology` antes de arrancar su contenedor principal para evitar fallos por colas ausentes en un despliegue limpio.
- H6: Como responsable de seguridad quiero reutilizar el ServiceAccount, los secretos y la conectividad RabbitMQ ya existentes, sin abrir puertos ni políticas de red nuevos y conservando la postura de seguridad.
- H7: Como operador quiero conservar sin cambios la configuración SMTP de `notifications-api`, las variables de `panel-api`, `BROWSER_ORIGINS` de `account-api`, el resto de servicios y la topología pública.

## Requisitos funcionales (criterios de aceptación en EARS)

- RF-1: EL SISTEMA no exigirá `NOTIFICATIONS_API_BASE_URL` a `account-api` para el envío de correos de cuenta en este corte.
- RF-2: EL SISTEMA entregará a `account-api` la variable `RABBITMQ_HOST` con el valor `rabbitmq.platform.svc.cluster.local`.
- RF-3: EL SISTEMA entregará a `account-api` la variable `RABBITMQ_USERNAME` con el valor `app`.
- RF-4: EL SISTEMA entregará a `account-api` la variable `RABBITMQ_PASSWORD` desde la clave `rabbitmq-password` de `app-secrets`.
- RF-5: EL SISTEMA declarará las variables `RABBITMQ_HOST`, `RABBITMQ_USERNAME` y `RABBITMQ_PASSWORD` de `account-api` en una definición común para Minikube y Hostinger, sin duplicar manifiestos completos.
- RF-6: DONDE el entorno sea Minikube, EL SISTEMA entregará a `account-api` las variables `RABBITMQ_HOST`, `RABBITMQ_USERNAME` y `RABBITMQ_PASSWORD` con los valores y la referencia de secreto definidos.
- RF-7: DONDE el entorno sea Hostinger, EL SISTEMA entregará a `account-api` las variables `RABBITMQ_HOST`, `RABBITMQ_USERNAME` y `RABBITMQ_PASSWORD` con los valores y la referencia de secreto definidos.
- RF-8: EL SISTEMA conservará sin cambios las variables existentes de `account-api` de base de datos, Google, S3, `BROWSER_ORIGINS`, sesión, URL pública, telemetría y opciones de JVM.
- RF-9: EL SISTEMA no creará secretos nuevos ni modificará los secretos existentes para este corte.
- RF-10: EL SISTEMA dispondrá del exchange durable `accounts` de tipo topic en la topología RabbitMQ base, común a Minikube y Hostinger.
- RF-11: EL SISTEMA dispondrá de la cola durable `account.email`.
- RF-12: EL SISTEMA enlazará la cola durable `account.email` al exchange `accounts` con la routing key `account.email`.
- RF-13: EL SISTEMA configurará la cola durable `account.email` con dead-letter hacia `account.email.retry`.
- RF-14: EL SISTEMA dispondrá de la cola durable `account.email.retry` con TTL de 30 segundos que devuelve los mensajes a `account.email`.
- RF-15: EL SISTEMA dispondrá de la cola durable `account.email.dlq` con retención de 14 días para inspección.
- RF-16: CUANDO se aplique la topología RabbitMQ más de una vez, EL SISTEMA no duplicará exchanges, colas ni enlaces existentes.
- RF-17: EL SISTEMA conservará sin cambios los exchanges, colas, argumentos y enlaces RabbitMQ existentes.
- RF-18: CUANDO arranque un pod de `account-api`, EL SISTEMA esperará a que el Job `rabbitmq-topology` exista antes de iniciar su contenedor principal.
- RF-19: CUANDO arranque un pod de `account-api`, EL SISTEMA esperará a que el Job `rabbitmq-topology` complete antes de iniciar su contenedor principal.
- RF-20: EL SISTEMA reutilizará el ServiceAccount `rabbitmq-topology-waiter` existente y el patrón de initContainers de espera ya usado por las otras APIs para `account-api`.
- RF-21: EL SISTEMA habilitará el montaje del token del ServiceAccount `rabbitmq-topology-waiter` en `account-api` para permitir la espera del Job.
- RF-22: EL SISTEMA conservará sin cambios el RBAC existente de `rabbitmq-topology-waiter` sin crear permisos nuevos.
- RF-23: EL SISTEMA conservará la postura de seguridad existente de `account-api` de ejecución no root, filesystem de solo lectura, sondas, límites y capacidades descartadas al añadir la espera del Job.
- RF-24: EL SISTEMA conservará sin cambios la configuración RabbitMQ existente de `notifications-api`.
- RF-25: EL SISTEMA conservará sin cambios las variables `SMTP_*` existentes de `notifications-api`.
- RF-26: EL SISTEMA conservará sin cambios la variable `BROWSER_ORIGINS` existente de `account-api`.
- RF-27: EL SISTEMA conservará sin cambios la configuración de `panel-api`, incluida `NOTIFICATIONS_API_BASE_URL`, y la configuración del resto de los servicios.
- RF-28: EL SISTEMA reutilizará la conectividad RabbitMQ TCP `5672` ya permitida dentro del namespace `apps` y desde `notifications-api` sin abrir puertos ni políticas de red nuevas.
- RF-29: EL SISTEMA no modificará la topología pública, Ingress, DNS, certificados ni Terraform.
- RF-30: EL SISTEMA no modificará los pipelines de CI/CD.
- RF-31: EL SISTEMA no requerirá documentación manual nueva en `docs/` para este corte.
- RF-32: CUANDO se despliegue cualquiera de los dos entornos, EL SISTEMA dejará la topología `accounts`/`account.email` y las variables RabbitMQ de `account-api` disponibles sin pasos manuales adicionales dentro del clúster.
- RF-33: EL SISTEMA mantendrá en verde la validación, el lint, las políticas y la comprobación de coherencia con `make verify`.

## Requisitos no funcionales

- Asincronía y desacoplamiento: el envío de correos de cuenta usa RabbitMQ y outbox transaccional en `account-api`; `NOTIFICATIONS_API_BASE_URL` no es requisito para `account-api` ni existe dependencia HTTP para este flujo.
- Paridad de entornos: las variables RabbitMQ de `account-api` y la topología `accounts`/`account.email` se definen una sola vez en la base común y Minikube y Hostinger las heredan.
- Durabilidad e idempotencia: el exchange y las colas son durables; aplicar la topología más de una vez no duplica recursos.
- Arranque ordenado: `account-api` no inicia su contenedor principal hasta que el Job `rabbitmq-topology` exista y complete.
- Reutilización sin secretos nuevos: las credenciales salen de `app-secrets`/`rabbitmq-password` existente; no se agregan claves ni se modifican secretos.
- Conectividad acotada: solo se usa la comunicación RabbitMQ TCP `5672` ya permitida dentro del namespace `apps`; no se amplían puertos, hosts ni políticas de red.
- Valores fijos de la topología: cola de reintento con TTL de 30 segundos y cola de agotados con retención de 14 días.
- Conservación: no se alteran la configuración SMTP de `notifications-api`, la configuración RabbitMQ de `notifications-api`, `BROWSER_ORIGINS`, `panel-api` ni el resto de los servicios.
- Postura de seguridad: se conservan ejecución no root, filesystem de solo lectura, sondas, límites y capacidades descartadas en `account-api`.
- Sin cambios de topología pública, Ingress, DNS, certificados, Terraform ni CI/CD, y sin documentación manual nueva; el gate de calidad es `make verify`.

## Casos límite

- `account-api` creado antes que el Job `rabbitmq-topology`: queda en `Init` esperando que el Job exista y complete; no entra en `CrashLoopBackOff` ni arranca el contenedor principal antes de la topología.
- Job `rabbitmq-topology` ausente o fallido: `account-api` permanece en espera y el operador ve el fallo en el Job; no se inventa una ruta HTTP alternativa ni se usa `NOTIFICATIONS_API_BASE_URL`.
- Aplicación repetida de la topología: no se duplican exchanges, colas ni enlaces; si los argumentos de una cola existente no coinciden, el broker responde `PRECONDITION_FAILED` y el Job falla visiblemente.
- Reinicio del broker con mensajes en cola: las colas durables y los mensajes no caducados se conservan mientras el volumen persistente y el TTL lo permitan.
- `notifications-api` sin consumidor disponible: los mensajes permanecen en la cola durable `account.email`; la infraestructura no sustituye RabbitMQ por otra ruta.
- Mensaje rechazado por el consumidor con `requeue=false`: se dirige a `account.email.retry`, que lo retiene 30 segundos y lo devuelve a `account.email`; un mensaje agotado enviado a `account.email.dlq` queda retenido 14 días para inspección.
- Ausencia de `NOTIFICATIONS_API_BASE_URL` en `account-api`: no impide el arranque ni es un requisito de este corte; `panel-api` conserva su propia variable sin cambios.
- Hostinger con el secreto existente en placeholder: la configuración sigue referenciando `app-secrets`/`rabbitmq-password`; no se agregan claves ni valores nuevos y la actualización real del secreto queda fuera de este corte.
- Cambios en la conectividad: cualquier acceso adicional fuera de RabbitMQ TCP `5672` ya permitido dentro de `apps` queda fuera de esta conexión y no debe agregarse.
- Nuevas variables en `account-api`: cualquier variable previa de base de datos, Google, S3, sesión, URL pública, telemetría o JVM se conserva al añadir las variables RabbitMQ.

## Fuera de alcance

- Implementar en `account-api` el registro, login, verificación, reenvío, recuperación, reset, tokens, sesiones, el outbox transaccional, su relay, el productor RabbitMQ, el conteo de intentos o la publicación a la cola de agotados.
- Agregar `NOTIFICATIONS_API_BASE_URL` a `account-api` o implementar una llamada HTTP a `notifications-api` para correos de cuenta.
- Implementar en `notifications-api` el consumidor de `account.email`, las plantillas, la construcción de links, el envío SMTP, los reintentos o la publicación a la DLQ.
- Cambiar el comportamiento de autenticación de `panel-api`, las pantallas de `client-web` o las pestañas de `panel-web`.
- Crear secretos nuevos, modificar `app-secrets`, `platform-secrets`, `secrets.enc.yaml`, las variables `SMTP_*` o `BROWSER_ORIGINS`.
- Cambiar el despliegue de RabbitMQ, su usuario `app`, su vhost `friendly`, su PVC, sus sondas, su imagen o la topología RabbitMQ existente.
- Exponer `notifications-api` o RabbitMQ públicamente, cambiar Ingress, DNS, certificados, NetworkPolicies o topología del clúster.
- Modificar el Service de `notifications-api`, su puerto `8080`, la configuración de `panel-api` o la de otros servicios.
- Agregar documentación manual nueva en `docs/`; la conexión no requiere configuración manual nueva.
- Cambiar código de aplicaciones, Terraform o pipelines de CI/CD.

## Criterios de finalización

- En Minikube, la configuración de `account-api` contiene `RABBITMQ_HOST=rabbitmq.platform.svc.cluster.local`, `RABBITMQ_USERNAME=app` y `RABBITMQ_PASSWORD` por `secretKeyRef` a `app-secrets/rabbitmq-password`, conserva sus variables previas y no requiere `NOTIFICATIONS_API_BASE_URL`.
- En Hostinger, la configuración de `account-api` contiene las mismas tres variables RabbitMQ con los mismos valores y referencia de secreto, conserva sus variables previas y no requiere `NOTIFICATIONS_API_BASE_URL`.
- El render de ambos entornos muestra el exchange durable `accounts` de tipo topic, la cola durable `account.email` enlazada con routing key `account.email` y dead-letter a `account.email.retry`, la cola durable `account.email.retry` con TTL de 30 segundos que devuelve a `account.email` y la cola durable `account.email.dlq` con retención de 14 días, sin alterar la topología existente.
- El render de ambos entornos muestra `account-api` con el ServiceAccount `rabbitmq-topology-waiter`, montaje de token habilitado e initContainers que esperan a que `job/rabbitmq-topology` exista y complete antes del contenedor principal, conservando su postura de seguridad y sin cambios en el RBAC existente.
- No se añaden secretos nuevos y permanecen intactos la configuración RabbitMQ y SMTP de `notifications-api`, `BROWSER_ORIGINS`, `NOTIFICATIONS_API_BASE_URL` de `panel-api` y la configuración del resto de los servicios.
- La conectividad RabbitMQ TCP `5672` ya permitida dentro de `apps` se reutiliza sin puertos, políticas de red, Ingress, DNS, certificados, Terraform, CI/CD ni documentación nueva.
- La renderización de ambos entornos valida en verde con `make verify`.
- Si el clúster está disponible, se comprueba que el Job `rabbitmq-topology` completa, que `account-api` espera la topología antes de arrancar y que las colas `account.email`, `account.email.retry` y `account.email.dlq` existen con sus argumentos.
- Todos los RF quedan verificados sobre la configuración renderizada de cada entorno.

## Dudas abiertas

Ninguna.
