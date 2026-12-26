# Spec 008 — Configuración SMTP de Brevo, Mailpit local y secretos de email

## Contexto y objetivo

`notifications-api` ya existe y consume eventos, pero la infraestructura todavía no le entrega configuración SMTP ni existe un destino local para capturar correos. Para habilitar el envío transaccional sin tocar el código de las aplicaciones, la infraestructura debe entregar las variables SMTP en ambos entornos, usar Brevo en producción/Hostinger y Mailpit en Minikube, mantener las credenciales SMTP fuera de git mediante `app-secrets` y SOPS, y documentar la configuración manual de Brevo, DNS, secretos y reinicio de pods. Mailpit solo vive en Minikube y ninguna credencial SMTP real se escribe en el repositorio.

## Usuarios / actores

- Operador de infraestructura que despliega Minikube o Hostinger.
- `notifications-api`, que consume la configuración SMTP para enviar correos.
- Desarrollador local que captura e inspecciona correos con Mailpit.
- Responsable de seguridad que mantiene las credenciales SMTP fuera del repositorio en texto claro.
- Operador que administra la cuenta de Brevo, el DNS del dominio y los secretos cifrados.

## Historias de usuario

- H1: Como operador quiero que `notifications-api` reciba la configuración SMTP en ambos entornos sin cambios en el código de la aplicación.
- H2: Como operador quiero que producción/Hostinger use Brevo como relé SMTP con el remitente del dominio propio.
- H3: Como desarrollador local quiero que Minikube use Mailpit para capturar los correos y poder verlos en su interfaz web.
- H4: Como responsable de seguridad quiero que las credenciales SMTP vivan en `app-secrets`, con valores locales en Minikube y placeholder cifrado con SOPS en Hostinger, sin credenciales reales en git.
- H5: Como operador quiero una guía manual con la cuenta de Brevo, la clave SMTP, los registros SPF/DKIM/DMARC, la actualización de secretos con SOPS y el reinicio de pods.
- H6: Como operador quiero que Mailpit exista solo en Minikube y que sus puertos tengan acceso de red acotado.

## Requisitos funcionales (criterios de aceptación en EARS)

- RF-1: EL SISTEMA entregará a `notifications-api` la variable `SMTP_HOST`.
- RF-2: EL SISTEMA entregará a `notifications-api` la variable `SMTP_PORT`.
- RF-3: EL SISTEMA entregará a `notifications-api` la variable `SMTP_USERNAME`.
- RF-4: EL SISTEMA entregará a `notifications-api` la variable `SMTP_PASSWORD`.
- RF-5: EL SISTEMA entregará a `notifications-api` la variable `SMTP_FROM`.
- RF-6: EL SISTEMA entregará a `notifications-api` la variable `SMTP_FROM_NAME`.
- RF-7: EL SISTEMA entregará a `notifications-api` la variable `SMTP_STARTTLS`.
- RF-8: EL SISTEMA obtendrá `SMTP_USERNAME` de la clave `smtp-username` de `app-secrets`.
- RF-9: EL SISTEMA obtendrá `SMTP_PASSWORD` de la clave `smtp-password` de `app-secrets`.
- RF-10: DONDE el entorno sea Hostinger, EL SISTEMA entregará `SMTP_HOST` con el valor `smtp-relay.brevo.com`.
- RF-11: DONDE el entorno sea Hostinger, EL SISTEMA entregará `SMTP_PORT` con el valor `587`.
- RF-12: DONDE el entorno sea Hostinger, EL SISTEMA entregará `SMTP_STARTTLS` con el valor `true`.
- RF-13: DONDE el entorno sea Hostinger, EL SISTEMA entregará `SMTP_FROM` con el valor `no-reply@friendly-e-shop.cloud`.
- RF-14: DONDE el entorno sea Hostinger, EL SISTEMA entregará `SMTP_FROM_NAME` con el valor `Friendly E-Shop`.
- RF-15: DONDE el entorno sea Minikube, EL SISTEMA entregará `SMTP_HOST` con el valor `mailpit.platform.svc.cluster.local`.
- RF-16: DONDE el entorno sea Minikube, EL SISTEMA entregará `SMTP_PORT` con el valor `1025`.
- RF-17: DONDE el entorno sea Minikube, EL SISTEMA entregará `SMTP_STARTTLS` con el valor `false`.
- RF-18: DONDE el entorno sea Minikube, EL SISTEMA no exigirá autenticación SMTP a `notifications-api`.
- RF-19: DONDE el entorno sea Minikube, EL SISTEMA desplegará Mailpit en el namespace `platform`.
- RF-20: EL SISTEMA permitirá a Mailpit aceptar correo SMTP en el puerto `1025` dentro del clúster.
- RF-21: EL SISTEMA expondrá la interfaz web de Mailpit en el puerto `8025` dentro del clúster.
- RF-22: DONDE el entorno sea Minikube, EL SISTEMA publicará la interfaz web de Mailpit en el host `mailpit.friendly-e-shop.test`.
- RF-23: SI el entorno es Hostinger, ENTONCES EL SISTEMA no desplegará Mailpit.
- RF-24: EL SISTEMA permitirá el acceso de red desde el namespace `apps` al puerto `1025` de Mailpit en `platform`.
- RF-25: EL SISTEMA permitirá el acceso de red desde el ingress al puerto `8025` de Mailpit en `platform`.
- RF-26: EL SISTEMA no expondrá el puerto SMTP `1025` de Mailpit a través del ingress ni fuera del clúster.
- RF-27: EL SISTEMA indicará en la preparación local del clúster y en la documentación de inicio local el mapeo de `mailpit.friendly-e-shop.test` a `127.0.0.1`.
- RF-28: EL SISTEMA incluirá la clave `smtp-username` en `app-secrets` de Minikube con un valor exclusivo de desarrollo local.
- RF-29: EL SISTEMA incluirá la clave `smtp-password` en `app-secrets` de Minikube con un valor exclusivo de desarrollo local.
- RF-30: EL SISTEMA incluirá la clave `smtp-username` con valor `REPLACE_ME` en el placeholder de secretos de Hostinger.
- RF-31: EL SISTEMA incluirá la clave `smtp-password` con valor `REPLACE_ME` en el placeholder de secretos de Hostinger.
- RF-32: EL SISTEMA no escribirá credenciales SMTP reales en el repositorio ni en `secrets.enc.yaml`.
- RF-33: EL SISTEMA dejará la actualización de `secrets.enc.yaml` como paso manual del operador documentado en `docs/email-smtp.md`.
- RF-34: SI faltan las credenciales SMTP reales en Hostinger, ENTONCES EL SISTEMA no inventará valores y el operador deberá completarlos y recifrarlos según la documentación.
- RF-35: EL SISTEMA incluirá en `docs/email-smtp.md` la configuración manual de la cuenta de Brevo.
- RF-36: EL SISTEMA documentará en `docs/email-smtp.md` la obtención y el uso de la clave SMTP de Brevo.
- RF-37: EL SISTEMA documentará en `docs/email-smtp.md` la configuración DNS de SPF, DKIM y DMARC del dominio.
- RF-38: EL SISTEMA documentará en `docs/email-smtp.md` la actualización de los secretos SMTP con SOPS y su recifrado.
- RF-39: EL SISTEMA documentará en `docs/email-smtp.md` el reinicio de los pods de `notifications-api` tras actualizar los secretos.
- RF-40: EL SISTEMA referenciará `docs/email-smtp.md` desde `docs/secrets.md`.
- RF-41: EL SISTEMA mantendrá la configuración SMTP común en la base y aplicará solo las diferencias de Minikube en el overlay local, sin duplicar manifiestos completos.
- RF-42: EL SISTEMA aplicará a Mailpit la postura de seguridad del clúster con ejecución no root, capacidades descartadas, límites de recursos y sondas.
- RF-43: EL SISTEMA mantendrá las validaciones existentes de validación, lint, políticas y coherencia en verde con los cambios.

## Requisitos no funcionales

- Paridad base/overlay: las variables SMTP comunes y los valores de producción viven en la definición base; Minikube solo sobrescribe lo específico del entorno local.
- Confidencialidad: ninguna credencial SMTP real aparece en claro en el repositorio ni en `secrets.enc.yaml`; en Hostinger viaja cifrada con SOPS.
- Aislamiento de entorno: Mailpit solo existe en Minikube; Hostinger no lo despliega ni lo publica.
- Acceso de red acotado: SMTP de Mailpit solo desde `apps`; interfaz web solo desde el ingress; SMTP nunca publicado fuera del clúster.
- Postura de seguridad: Mailpit cumple ejecución no root, descarte de capacidades, límites de recursos, sondas y política de red.
- Conservación: los demás servicios, sus variables, sus secretos y la estructura base/overlay no se alteran.
- Sin cambios de código de aplicación, Terraform ni CI/CD; el gate de calidad es `make verify`.

## Casos límite

- Hostinger sin credenciales SMTP reales: el placeholder conserva `REPLACE_ME` y el operador debe completar y recifrar según `docs/email-smtp.md`; no se inventan valores.
- `secrets.enc.yaml` desactualizado y sin las claves SMTP: el operador debe re-cifrar y aplicar el secreto antes de reiniciar los pods.
- Minikube sin autenticación SMTP: `notifications-api` apunta a Mailpit en el puerto `1025` sin usuario ni contraseña y sin STARTTLS.
- Mailpit reiniciado: los correos capturados pueden perderse; no se exige persistencia para el entorno local.
- `mailpit.friendly-e-shop.test` sin mapeo a `127.0.0.1`: la interfaz no abre hasta agregar el mapeo indicado en la preparación local.
- Acceso al puerto SMTP `1025` de Mailpit desde el ingress o fuera del clúster: debe quedar denegado por la política de red.
- Hostinger sin Mailpit: el render de producción no contiene Deployment, Service, Ingress ni NetworkPolicy de Mailpit.
- `notifications-api` conserva sus variables previas (base de datos, mensajería, telemetría) al añadirse las SMTP.
- Valores de producción con comillas o booleanos: `SMTP_PORT` se entrega como número en texto y `SMTP_STARTTLS` como booleano en texto (`true`/`false`).
- Actualización de secretos con el pod ya corriendo: el reinicio de `notifications-api` es necesario para releer las variables inyectadas.

## Fuera de alcance

- Implementar en `notifications-api` el envío real de correos, el adaptador SMTP, las plantillas, los reintentos, la DLQ o el manejo de rebotes y quejas.
- Conectar notificaciones de vendedor o comprador, resolver el email del destinatario o modificar eventos y contratos de las aplicaciones.
- Crear la cuenta real de Brevo, comprar o cambiar el dominio, o aplicar registros DNS reales desde el repositorio; solo se documenta el procedimiento manual.
- Escribir credenciales reales en git ni modificar `secrets.enc.yaml` con valores reales o recifrarlo en este corte.
- Desplegar Mailpit en Hostinger o en cualquier entorno distinto de Minikube.
- Exponer el puerto SMTP `1025` de Mailpit fuera del clúster o persistir los correos capturados.
- Cambiar código de aplicaciones, Terraform, pipelines de CI/CD, Ingress de producción, certificados o los secretos existentes de otros servicios.

## Criterios de finalización

- `notifications-api` recibe `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_FROM_NAME` y `SMTP_STARTTLS` en su configuración base, con usuario y contraseña referenciando `app-secrets` (`smtp-username`, `smtp-password`).
- En Hostinger la configuración efectiva es `SMTP_HOST=smtp-relay.brevo.com`, `SMTP_PORT=587`, `SMTP_STARTTLS=true`, `SMTP_FROM=no-reply@friendly-e-shop.cloud` y `SMTP_FROM_NAME=Friendly E-Shop`.
- En Minikube la configuración efectiva es `SMTP_HOST=mailpit.platform.svc.cluster.local`, `SMTP_PORT=1025`, `SMTP_STARTTLS=false` y sin autenticación SMTP.
- Mailpit se despliega solo en Minikube, namespace `platform`, con SMTP en `1025` y UI en `8025`, publicado en `http://mailpit.friendly-e-shop.test`, con acceso de red acotado desde `apps` y desde el ingress.
- El render de Hostinger no incluye Mailpit.
- `app-secrets` de Minikube contiene `smtp-username` y `smtp-password` con valores locales; el placeholder de Hostinger contiene ambas claves con `REPLACE_ME`; `secrets.enc.yaml` no se modifica en este corte.
- `docs/email-smtp.md` cubre cuenta Brevo, clave SMTP, SPF/DKIM/DMARC, actualización SOPS y reinicio de pods, y `docs/secrets.md` lo referencia.
- La preparación local del clúster y la documentación de inicio indican el mapeo de `mailpit.friendly-e-shop.test` a `127.0.0.1`.
- `make verify` termina en verde y no se añaden credenciales reales al repositorio.

## Dudas abiertas

Ninguna.
