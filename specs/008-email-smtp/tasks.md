# Tareas 008 — Configuración SMTP de Brevo, Mailpit local y secretos de email

Ordenadas por dependencia. Cada tarea ~20–30 min. Solo toca `infra`; no modifica código de aplicaciones, Terraform, CI/CD ni `secrets.enc.yaml` con valores reales. Gate final: `make verify`.

## Configuración base de `notifications-api`

- [x] **T1. Declarar las variables SMTP de producción en la base de `notifications-api`**
  - Cubierta: RF-1, RF-2, RF-3, RF-4, RF-5, RF-6, RF-7, RF-8, RF-9, RF-10, RF-11, RF-12, RF-13, RF-14, RF-41
  - En `kubernetes/base/notifications-api/deployment.yaml`, contenedor `notifications-api`, añadir a `env` sin reescribir las existentes: `SMTP_HOST=smtp-relay.brevo.com`, `SMTP_PORT="587"`, `SMTP_USERNAME` por `secretKeyRef` a `app-secrets/smtp-username`, `SMTP_PASSWORD` por `secretKeyRef` a `app-secrets/smtp-password`, `SMTP_FROM=no-reply@friendly-e-shop.cloud`, `SMTP_FROM_NAME=Friendly E-Shop` y `SMTP_STARTTLS="true"`. No introducir credenciales literales ni duplicar SMTP en el overlay de Hostinger.
  - Done when: `kustomize build kubernetes/overlays/hostinger` muestra las siete variables SMTP con valores de Brevo y ambos `secretKeyRef`, y conserva `DATABASE_*`, `KAFKA_BOOTSTRAP_SERVERS`, `RABBITMQ_*`, `OTEL_RESOURCE_ATTRIBUTES` y `JAVA_TOOL_OPTIONS`.

- [x] **T2. Crear el parche SMTP de Minikube, sin autenticación, y registrarlo**
  - Cubierta: RF-15, RF-16, RF-17, RF-18, RF-41
  - Crear `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml` (parche estratégico para el Deployment `notifications-api` en `apps`, contenedor `notifications-api`) que sobrescriba `SMTP_HOST=mailpit.platform.svc.cluster.local`, `SMTP_PORT="1025"` y `SMTP_STARTTLS="false"`, y elimine `SMTP_USERNAME` y `SMTP_PASSWORD` heredados con `$patch: delete` usando `name` como clave de merge. Conservar `SMTP_FROM` y `SMTP_FROM_NAME` de la base. Registrar el parche en `kubernetes/overlays/minikube/kustomization.yaml` sin tocar `debug.yaml` ni `live.yaml`.
  - Done when: `kustomize build kubernetes/overlays/minikube` deja en `notifications-api` los tres valores locales, no contiene `SMTP_USERNAME`/`SMTP_PASSWORD` y conserva las variables previas; Hostinger mantiene Brevo y los `secretKeyRef`.

## Mailpit solo en Minikube

- [x] **T3. Desplegar Mailpit (Deployment y Service) en recursos de Minikube**
  - Cubierta: RF-19, RF-20, RF-21, RF-42
  - Crear `kubernetes/overlays/minikube/resources/mailpit.yaml` con Deployment y Service `mailpit` en namespace `platform`, labels `app.kubernetes.io/name: mailpit` y `app.kubernetes.io/part-of: friendly-e-shop`, una réplica, imagen con tag fijo (nunca `latest`), puertos `smtp/1025` y `http/8025`, sin variables `MP_SMTP_AUTH*` y sin persistencia. Aplicar postura: `runAsNonRoot: true`, `runAsUser`/`runAsGroup`/`fsGroup` no root, `seccompProfile: RuntimeDefault`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `readOnlyRootFilesystem: true` con `emptyDir` en `/tmp`, sondas HTTP de readiness/liveness sobre `8025` y requests/limits de CPU y memoria. El Service usa selector `app.kubernetes.io/name: mailpit` con puertos nombrados `smtp/1025` y `http/8025`. Registrar `resources/mailpit.yaml` en `kubernetes/overlays/minikube/kustomization.yaml`; no añadir nada a `base/platform` ni a `overlays/hostinger`.
  - Done when: el render de Minikube muestra Deployment y Service en `platform` con ambos puertos y la postura de seguridad, `make policy` no reporta hallazgos para `mailpit` y el render de Hostinger no contiene recursos `mailpit`.

- [x] **T4. Añadir el Ingress de Mailpit y evitar exponer el puerto SMTP**
  - Cubierta: RF-22, RF-23, RF-26
  - En `kubernetes/overlays/minikube/resources/mailpit.yaml`, añadir el Ingress `mailpit` en namespace `platform`, `ingressClassName: nginx`, host `mailpit.friendly-e-shop.test` con path `/` hacia el Service `mailpit` puerto `8025`, sin TLS ni redirección forzada como los demás hosts `.test`. No referenciar el puerto `1025` en ningún Ingress.
  - Done when: el render de Minikube contiene el Ingress `mailpit` apuntando solo a `mailpit:8025` y el de Hostinger no contiene Deployment, Service, Ingress ni NetworkPolicy de Mailpit.

- [x] **T5. Añadir la NetworkPolicy `mailpit-ingress` en Minikube**
  - Cubierta: RF-24, RF-25, RF-26
  - En `kubernetes/overlays/minikube/resources/network-policies.yaml`, añadir la NetworkPolicy `mailpit-ingress` en namespace `platform` con `podSelector` por `app.kubernetes.io/name: mailpit`, `policyTypes: [Ingress]`, una regla desde `namespaceSelector` `kubernetes.io/metadata.name: apps` hacia TCP `1025` y otra desde `namespaceSelector` `kubernetes.io/metadata.name: ingress-nginx` hacia TCP `8025`. No permitir `ingress-nginx` hacia `1025` ni modificar `kubernetes/base/platform/network-policies.yaml` o políticas de Hostinger.
  - Done when: el render de Minikube muestra solo esas dos reglas en `mailpit-ingress`, el render de Hostinger no la contiene y la política base de `platform` permanece intacta.

- [x] **T6. Añadir la pista local del host `mailpit.friendly-e-shop.test`**
  - Cubierta: RF-27
  - En `scripts/cluster/create.sh`, sumar `mailpit.friendly-e-shop.test` a la línea `log_info "127.0.0.1 ..."` junto a los hosts existentes. En `README.md`, añadir `Mailpit | http://mailpit.friendly-e-shop.test` a la tabla de endpoints locales y `mailpit.friendly-e-shop.test` a la lista de hosts mapeados a `127.0.0.1` en `/etc/hosts`.
  - Done when: `bash -n scripts/cluster/create.sh` pasa y `scripts/cluster/create.sh` y `README.md` indican el mapeo de `mailpit.friendly-e-shop.test` a `127.0.0.1` y la URL `http://mailpit.friendly-e-shop.test`.

## Secretos SMTP

- [x] **T7. Declarar credenciales SMTP locales en `app-secrets` de Minikube**
  - Cubierta: RF-28, RF-29, RF-32
  - En `kubernetes/overlays/minikube/resources/secrets.yaml`, dentro de `app-secrets`, añadir `smtp-username` y `smtp-password` con valores explícitamente locales y no productivos. No añadirlas a `platform-secrets` ni a `observability-secrets` y no reutilizar valores de producción.
  - Done when: el render de Minikube muestra ambas claves en `app-secrets` de `apps` y `scripts/checks/secret-hygiene.sh` sigue en verde.

- [x] **T8. Declarar placeholders SMTP de Hostinger sin tocar `secrets.enc.yaml`**
  - Cubierta: RF-30, RF-31, RF-32, RF-33, RF-34
  - En `kubernetes/overlays/hostinger/secrets.placeholder.yaml`, dentro de `app-secrets`, añadir `smtp-username: REPLACE_ME` y `smtp-password: REPLACE_ME`. No modificar `kubernetes/overlays/hostinger/secrets.enc.yaml`, no escribir credenciales reales y no inventar valores si faltan; la actualización y el recifrado quedan como paso manual del operador.
  - Done when: el placeholder contiene ambas claves con `REPLACE_ME`, `git status --short` no muestra cambios en `secrets.enc.yaml` y `make consistency` acepta los `secretKeyRef` SMTP de la base.

## Documentación manual

- [x] **T9. Escribir `docs/email-smtp.md`: cuenta de Brevo, clave SMTP, DNS y Mailpit local**
  - Cubierta: RF-27, RF-32, RF-35, RF-36, RF-37
  - Crear `docs/email-smtp.md` con: creación/aprobación de la cuenta de Brevo, verificación del remitente/dominio `friendly-e-shop.cloud` y consideraciones del plan gratuito; obtención y uso de la clave SMTP (usuario y clave, host `smtp-relay.brevo.com`, puerto `587`, STARTTLS activo, remitente `no-reply@friendly-e-shop.cloud` / `Friendly E-Shop`) y su correspondencia con `smtp-username`/`smtp-password` de `app-secrets`; registros DNS SPF, DKIM y DMARC copiando los valores exactos de Brevo (sin inventar valores) con comandos `dig`; uso local de Mailpit (`http://mailpit.friendly-e-shop.test`, mapeo a `127.0.0.1`, `minikube tunnel`, SMTP interno `mailpit.platform.svc.cluster.local:1025` sin auth y alternativa con `port-forward`). No escribir credenciales reales.
  - Done when: `docs/email-smtp.md` cubre cuenta Brevo, clave SMTP, SPF/DKIM/DMARC y Mailpit local, sin credenciales ni valores DNS reales inventados.

- [x] **T10. Documentar actualización SOPS, reinicio de pods y verificación en `docs/email-smtp.md`**
  - Cubierta: RF-33, RF-34, RF-38, RF-39
  - Añadir a `docs/email-smtp.md` el procedimiento manual de Hostinger: completar las claves reales en la copia local de `secrets.placeholder.yaml`, cifrar con `AGE_RECIPIENT=... ./scripts/secrets/encrypt.sh`, restaurar el placeholder con `git checkout --`, comprobar que el descifrado no contiene `REPLACE_`, commitear solo `secrets.enc.yaml` y desplegar según `docs/hostinger-secrets.md` (si faltan credenciales reales no se inventan valores). Documentar `kubectl -n apps rollout restart deployment/notifications-api` y `rollout status`, verificando sin imprimir valores que las claves existen y usando el kubeconfig de Hostinger de `docs/hostinger-secrets.md`. Incluir comandos de verificación del `env` del pod, API/UI de Mailpit y ausencia de credenciales SMTP en claro en el repo.
  - Done when: el procedimiento es reproducible, enlaza `docs/hostinger-secrets.md` y `docs/secrets.md`, y no contiene secretos reales.

- [x] **T11. Referenciar `docs/email-smtp.md` desde `docs/secrets.md`**
  - Cubierta: RF-40
  - Actualizar `docs/secrets.md` para mencionar las claves `smtp-username`/`smtp-password` en el flujo de placeholder y recifrado de Hostinger, y enlazar a [`email-smtp.md`](email-smtp.md) para el procedimiento manual de Brevo y el reinicio de pods. Conservar las instrucciones existentes.
  - Done when: `docs/secrets.md` nombra las claves SMTP y enlaza `email-smtp.md`, sin añadir secretos en claro.

## Validación

- [x] **T12. Validar con `make verify` e inspeccionar los renders de ambos overlays**
  - Cubierta: RF-32, RF-41, RF-42, RF-43
  - Ejecutar `make verify` (validate + lint + policy + consistency). Revisar `kustomize build` de Minikube: `notifications-api` con `SMTP_HOST=mailpit.platform.svc.cluster.local`, `SMTP_PORT=1025`, `SMTP_STARTTLS=false`, sin `SMTP_USERNAME`/`SMTP_PASSWORD`, conservando `SMTP_FROM`, `SMTP_FROM_NAME` y variables previas; Mailpit en `platform` con Service `1025`/`8025`, Ingress a `8025` y NetworkPolicy `apps` → `1025` + `ingress-nginx` → `8025`; `app-secrets` con claves locales. Revisar Hostinger: valores de Brevo y `secretKeyRef`, placeholder con `REPLACE_ME`, sin recursos Mailpit y `secrets.enc.yaml` sin cambios. Confirmar que el diff no incluye aplicaciones, Terraform, CI/CD ni secretos reales.
  - Done when: `make verify` termina en verde, `secret-hygiene.sh` no reporta material sensible y los renders de Minikube y Hostinger coinciden con los criterios anteriores.

- [ ] **T13. Verificación operativa en Minikube (si está disponible)**
  - Cubierta: RF-19, RF-20, RF-21, RF-22, RF-24, RF-25, RF-26, RF-27, RF-42
  - Con Minikube activo: `make deploy`, confirmar pod `mailpit` listo en `platform`, abrir `http://mailpit.friendly-e-shop.test` con el mapeo a `/etc/hosts` y `minikube tunnel`, comprobar opcionalmente SMTP al Service `mailpit.platform.svc.cluster.local:1025` desde un pod de `apps` sin credenciales y verificar que `1025` no responde vía Ingress. Si el clúster no está disponible, dejar constancia y diferir solo esta verificación operativa.
  - Done when: Mailpit queda listo y accesible por UI, acepta SMTP interno sin auth y `1025` no es accesible vía Ingress, o la verificación operativa queda explícitamente diferida.

  > **Manual:** verificación operativa en Minikube diferida; requiere un clúster activo y no se ejecuta en esta pasada.

## Mapa RF → tareas

| RF | Tareas |
|---|---|
| RF-1 | T1, T12 |
| RF-2 | T1, T12 |
| RF-3 | T1, T12 |
| RF-4 | T1, T12 |
| RF-5 | T1, T12 |
| RF-6 | T1, T12 |
| RF-7 | T1, T12 |
| RF-8 | T1, T8, T12 |
| RF-9 | T1, T8, T12 |
| RF-10 | T1, T12 |
| RF-11 | T1, T12 |
| RF-12 | T1, T12 |
| RF-13 | T1, T12 |
| RF-14 | T1, T12 |
| RF-15 | T2, T12 |
| RF-16 | T2, T12 |
| RF-17 | T2, T12 |
| RF-18 | T2, T12 |
| RF-19 | T3, T12, T13 |
| RF-20 | T3, T12, T13 |
| RF-21 | T3, T12, T13 |
| RF-22 | T4, T12, T13 |
| RF-23 | T3, T4, T12 |
| RF-24 | T5, T12, T13 |
| RF-25 | T5, T12, T13 |
| RF-26 | T4, T5, T12, T13 |
| RF-27 | T6, T9, T13 |
| RF-28 | T7, T12 |
| RF-29 | T7, T12 |
| RF-30 | T8, T12 |
| RF-31 | T8, T12 |
| RF-32 | T7, T8, T9, T12 |
| RF-33 | T8, T10, T12 |
| RF-34 | T8, T10 |
| RF-35 | T9 |
| RF-36 | T9 |
| RF-37 | T9 |
| RF-38 | T10 |
| RF-39 | T10 |
| RF-40 | T11 |
| RF-41 | T1, T2, T12 |
| RF-42 | T3, T12, T13 |
| RF-43 | T12 |
