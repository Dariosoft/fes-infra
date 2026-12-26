# UML 008 — Configuración SMTP de Brevo, Mailpit local y secretos de email

Diagramas del desarrollo descrito por `spec.md`, `plan.md` y `tasks.md` para `infra`: configuración SMTP base de `notifications-api` con valores de Brevo, parche local de Minikube hacia Mailpit, Mailpit solo en Minikube con Ingress y NetworkPolicy, secretos SMTP por `app-secrets` y guía manual en `docs/email-smtp.md`.

Los diagramas muestran relaciones operativas relevantes y omiten dependencias transitivas ya explicadas por el manifiesto base, el parche del overlay o el recurso dueño.

## Secuencia — configuración SMTP y entrega de correo por entorno

```mermaid
sequenceDiagram
  actor OP as Operador
  participant KZ as kustomize build
  participant NA as notifications-api (apps)
  participant AS as app-secrets (apps)
  participant MP as Mailpit (platform)
  participant BR as Brevo smtp-relay.brevo.com:587
  participant UI as Navegador local

  OP->>KZ: renderizar overlay Minikube o Hostinger
  KZ->>NA: Deployment con env SMTP_* (base + parche Minikube si aplica)
  alt Minikube
    Note over NA: SMTP_HOST=mailpit.platform.svc.cluster.local<br/>SMTP_PORT=1025 · SMTP_STARTTLS=false<br/>sin SMTP_USERNAME/SMTP_PASSWORD
    NA->>MP: SMTP a mailpit.platform.svc.cluster.local:1025 sin auth
    Note over AS: claves locales smtp-username/smtp-password presentes por contrato, no inyectadas al pod
    OP->>UI: abrir http://mailpit.friendly-e-shop.test<br/>(/etc/hosts → 127.0.0.1 + minikube tunnel)
    UI->>MP: ingress-nginx → Service mailpit:8025
    MP-->>UI: correos capturados (efímeros)
  else Hostinger
    NA->>AS: secretKeyRef smtp-username / smtp-password (SOPS)
    Note over NA: SMTP_HOST=smtp-relay.brevo.com<br/>SMTP_PORT=587 · SMTP_STARTTLS=true<br/>SMTP_FROM=no-reply@friendly-e-shop.cloud
    NA->>BR: SMTP 587 con STARTTLS
    BR-->>NA: aceptación o rebote (envío real fuera de alcance)
  end
```

## Estructura — manifiestos base/overlay, Mailpit y secretos

```mermaid
flowchart TB
  subgraph docs["Documentación y pistas locales"]
    DOC["docs/email-smtp.md\ncuenta Brevo · clave SMTP\nSPF/DKIM/DMARC · SOPS · rollout\nMailpit local y verificación"]
    SECDOC["docs/secrets.md\nreferencia a email-smtp.md"]
    HINT["scripts/cluster/create.sh\nREADME.md\nmailpit.friendly-e-shop.test → 127.0.0.1"]
  end

  subgraph base["kubernetes/base"]
    NA["notifications-api/deployment.yaml\nnamespace apps\nSMTP_HOST=smtp-relay.brevo.com\nSMTP_PORT=\"587\"\nSMTP_FROM=no-reply@friendly-e-shop.cloud\nSMTP_FROM_NAME=Friendly E-Shop\nSMTP_STARTTLS=\"true\"\nSMTP_USERNAME ← secretKeyRef app-secrets/smtp-username\nSMTP_PASSWORD ← secretKeyRef app-secrets/smtp-password"]
  end

  subgraph minikube["kubernetes/overlays/minikube"]
    PATCH["patches/notifications-api/env-patch.yaml\nSMTP_HOST=mailpit.platform.svc.cluster.local\nSMTP_PORT=\"1025\"\nSMTP_STARTTLS=\"false\"\n$patch: delete SMTP_USERNAME y SMTP_PASSWORD"]
    MPD["resources/mailpit.yaml · Deployment mailpit\nnamespace platform\nsmtp/1025 · http/8025\nrunAsNonRoot · drop ALL · readOnlyRootFilesystem\nemptyDir /tmp · probes · requests/limits"]
    MPS["resources/mailpit.yaml · Service mailpit\nnamespace platform\nselector app.kubernetes.io/name: mailpit\nsmtp/1025 · http/8025"]
    MPI["resources/mailpit.yaml · Ingress mailpit\nnamespace platform\nmailpit.friendly-e-shop.test → service mailpit:8025"]
    MNP["resources/network-policies.yaml · NetworkPolicy mailpit-ingress\nnamespace platform\ningress: apps → TCP 1025\ningress-nginx → TCP 8025"]
    MKS["resources/secrets.yaml · app-secrets\nnamespace apps\nsmtp-username · smtp-password (valores locales no productivos)"]
  end

  subgraph hostinger["kubernetes/overlays/hostinger"]
    HK["kustomization.yaml\nhereda base sin parche SMTP\nsin recursos Mailpit"]
    HSP["secrets.placeholder.yaml\napp-secrets\nsmtp-username: REPLACE_ME\nsmtp-password: REPLACE_ME"]
    HSE["secrets.enc.yaml\napp-secrets cifrado con SOPS\nsin cambios en este corte"]
  end

  ING["ingress-nginx\nnamespace ingress-nginx"]
  BR["Brevo\nsmtp-relay.brevo.com:587\nSTARTTLS · no-reply@friendly-e-shop.cloud"]

  HINT -.->|mapeo local del host| ING
  ING -->|host mailpit.friendly-e-shop.test| MPI
  MPI -->|backend :8025| MPS
  MPS -->|selector| MPD
  MNP -.->|acota tráfico hacia pods| MPD
  PATCH -->|parche estratégico de env| NA
  NA -->|SMTP :1025 sin auth| MPS
  HK -.->|hereda env de Brevo| NA
  NA -->|SMTP :587 STARTTLS| BR
  MKS -.->|claves locales por contrato; el parche elimina su inyección| PATCH
  HSP -.->|scripts/secrets/encrypt.sh manual| HSE
  HSE -.->|secretKeyRef app-secrets| NA
  DOC -.->|procedimiento manual| HSE
  SECDOC -->|enlaza| DOC
```

## Rutas de archivos

| Recurso | Ruta |
|---|---|
| Variables SMTP base de `notifications-api` | `kubernetes/base/notifications-api/deployment.yaml` |
| Parche SMTP de Minikube | `kubernetes/overlays/minikube/patches/notifications-api/env-patch.yaml` (registrado en `kubernetes/overlays/minikube/kustomization.yaml`) |
| Mailpit (Deployment, Service, Ingress) | `kubernetes/overlays/minikube/resources/mailpit.yaml` |
| NetworkPolicy de Mailpit | `kubernetes/overlays/minikube/resources/network-policies.yaml` |
| Secretos SMTP de Minikube | `kubernetes/overlays/minikube/resources/secrets.yaml` (`app-secrets`) |
| Placeholder de Hostinger | `kubernetes/overlays/hostinger/secrets.placeholder.yaml` (`app-secrets`, `REPLACE_ME`) |
| Secreto cifrado de Hostinger | `kubernetes/overlays/hostinger/secrets.enc.yaml` (sin cambios en este corte) |
| Pistas de mapeo local | `scripts/cluster/create.sh`, `README.md` |
| Documentación manual | `docs/email-smtp.md` y referencia en `docs/secrets.md` |

No hay cambios de Terraform, CI/CD ni código de aplicación en este corte: todo es Kustomize, secretos de overlay y documentación, con `make verify` como gate de calidad.
