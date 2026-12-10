# UML 007 — Bucket y credenciales de imágenes de tienda (`shop-images`)

Diagramas del desarrollo descrito por `spec.md`, `plan.md` y `tasks.md` para `infra`: registro declarativo de buckets, aprovisionamiento idempotente de `shop-images`, credenciales dedicadas, cableado S3 de `account-api` y respaldo/restauración por bucket con carpeta local separada y ciclo de vida automático.

Los diagramas muestran relaciones operativas relevantes y omiten dependencias transitivas o pasos repetidos cuando ya los explica un recurso dueño (registro, manifiesto base u overlay).

## Estructura — scripts, manifiestos y secretos

```mermaid
flowchart TB
  subgraph lib["scripts/lib"]
    MINIO["minio.sh\nMINIO_BUCKETS · politica · claves · minio_dir_for"]
    COMMON["common.sh\nINFRA_ROOT · WORKSPACE · log_*"]
    KUBE["kube.sh\nk · wait_rollout"]
  end

  subgraph storage["scripts/storage"]
    ENSURE["ensure-bucket.sh\nitera buckets (mc mb + policy + user)"]
    BACKUP["backup-images.sh\nmc mirror bucket → carpeta local"]
    RESTORE["restore-images.sh\nmc mirror carpeta local → bucket"]
  end

  subgraph lifecycle["scripts · ciclo de vida"]
    DESTROY["cluster/destroy.sh\nrespaldo best-effort antes de minikube delete"]
    DEPLOY["deploy/deploy.sh\nensure-bucket + restore faltantes (RESTORE_OVERWRITE=0)"]
  end

  MAKEFILE["Makefile\nbackup-images · restore-images · destroy · deploy"]

  subgraph base["kubernetes/base"]
    ACC["account-api/deployment.yaml\nS3_ENDPOINT · S3_BUCKET=shop-images\nS3_ACCESS_KEY · S3_SECRET_KEY"]
    MI["platform/minio.yaml\nStatefulSet minio + PVC"]
    NP["platform/network-policies.yaml\nplatform-ingress: apps → 9000"]
  end

  subgraph overlays["kubernetes/overlays"]
    MKS["minikube/resources/secrets.yaml\napp-secrets: shop-images-* (dev)"]
    HSP["hostinger/secrets.placeholder.yaml\nshop-images-* = REPLACE_ME"]
    HSE["hostinger/secrets.enc.yaml\nSOPS"]
  end

  MAKEFILE --> BACKUP
  MAKEFILE --> RESTORE
  MAKEFILE --> DESTROY
  MAKEFILE --> DEPLOY
  COMMON -.->|source| MINIO
  MINIO -.->|source| ENSURE
  MINIO -.->|source| BACKUP
  MINIO -.->|source| RESTORE
  DEPLOY --> ENSURE
  DEPLOY --> RESTORE
  DESTROY --> BACKUP
  ACC -.->|secretKeyRef app-secrets| MKS
  ACC -.->|secretKeyRef app-secrets| HSP
  HSP -->|scripts/secrets/encrypt.sh| HSE
  ENSURE --> MI
  BACKUP --> MI
  RESTORE --> MI
  ACC -->|S3 :9000| MI
  MI -.->|puerto 9000 ya permitido| NP
```

## Secuencia — despliegue: aprovisionar y restaurar

```mermaid
sequenceDiagram
  actor OP as Operador
  participant D as scripts/deploy/deploy.sh
  participant E as scripts/storage/ensure-bucket.sh
  participant R as scripts/storage/restore-images.sh
  participant PS as platform-secrets
  participant AS as app-secrets
  participant MO as MinIO (platform, PVC)
  participant FS as media/images · media/shop-images

  OP->>D: make deploy
  D->>D: aplicar overlay y esperar MinIO
  D->>E: aprovisionar buckets del registro
  E->>PS: leer minio-root-user / minio-root-password (minio_forward)
  loop cada bucket: product-images, shop-images
    E->>MO: mc mb --ignore-existing <bucket>
    E->>MO: mc admin policy remove/create <bucket>-rw
    E->>AS: leer <bucket>-access-key / <bucket>-secret-key
    alt claves presentes
      E->>MO: mc admin user add (si falta) + policy attach
    else claves ausentes
      E-->>E: avisar y continuar sin inventar valores
    end
  end
  D->>R: RESTORE_OVERWRITE=0
  loop cada bucket con carpeta local
    R->>MO: mc mb --ignore-existing <bucket>
    R->>FS: leer carpeta del bucket
    R->>MO: mc mirror (solo faltantes)
  end
  D->>D: arrancar aplicaciones en lotes
```

Nota: `minio_forward` usa las credenciales **raíz** solo para administración; la aplicación nunca las recibe. `shop-images` se respalda en `media/shop-images` y `product-images` en `media/images`.

## Secuencia — destruir: respaldo best effort

```mermaid
sequenceDiagram
  actor OP as Operador
  participant X as scripts/cluster/destroy.sh
  participant B as scripts/storage/backup-images.sh
  participant MO as MinIO (buckets)
  participant FS as media/images · media/shop-images

  OP->>X: make destroy
  alt perfil Minikube Running
    X->>B: respaldo antes de borrar
    B->>MO: minio_forward + mc mirror --overwrite por bucket
    B->>FS: product-images → media/images · shop-images → media/shop-images
  else perfil detenido
    X->>X: omitir respaldo
  end
  X->>X: minikube delete (nunca bloqueado por el respaldo)
```

## Flujo — registro de buckets y política acotada

```mermaid
flowchart LR
  REG["registro en scripts/lib/minio.sh\nproduct-images → product-images-rw → media/images\nshop-images → shop-images-rw → media/shop-images"]
  ROOT["MinIO root\nplatform-secrets"]
  B1["Bucket product-images"]
  B2["Bucket shop-images"]
  P1["Política product-images-rw\nListBucket/GetBucketLocation\nPutObject/GetObject/DeleteObject"]
  P2["Política shop-images-rw\nListBucket/GetBucketLocation\nPutObject/GetObject/DeleteObject"]
  U1["Usuario product-images-* en app-secrets"]
  U2["Usuario shop-images-* en app-secrets"]
  APP["account-api\nS3_BUCKET=shop-images"]

  REG --> ROOT
  ROOT -->|mc mb --ignore-existing| B1
  ROOT -->|mc mb --ignore-existing| B2
  ROOT -->|mc admin policy create| P1
  ROOT -->|mc admin policy create| P2
  P1 --- B1
  P2 --- B2
  U1 -->|solo product-images| B1
  U2 -->|solo shop-images| B2
  APP -->|S3_ACCESS_KEY/S3_SECRET_KEY| U2
```

## Entorno Minikube — datos y respaldo separado

```mermaid
flowchart LR
  ACC["account-api\nS3_ENDPOINT / S3_BUCKET=shop-images\nS3_ACCESS_KEY / S3_SECRET_KEY"]
  MINIO["MinIO (platform)\nPVC local del nodo\n(datos vivos)"]
  IMG["media/images\nrespaldo product-images"]
  SHOP["media/shop-images\nrespaldo shop-images"]
  AS["app-secrets (dev)\nshop-images-access-key/secret-key"]
  ROOT["platform-secrets\nminio-root-*"]

  ACC -->|S3 :9000| MINIO
  ACC -.->|secretKeyRef| AS
  IMG <-->|mc mirror| MINIO
  SHOP <-->|mc mirror| MINIO
  ROOT -.->|mc admin vía port-forward| MINIO
```

## Entorno Hostinger — datos

```mermaid
flowchart LR
  ACC["account-api\nS3_ENDPOINT / S3_BUCKET=shop-images\nS3_ACCESS_KEY / S3_SECRET_KEY"]
  MINIO["MinIO (platform)\nPVC local-path K3s\n(datos vivos)"]
  AS["app-secrets (SOPS)\nshop-images-access-key/secret-key"]

  ACC -->|S3 :9000| MINIO
  ACC -.->|secretKeyRef| AS
```

Hostinger no usa carpeta local de respaldo: los objetos permanecen en el PVC y las credenciales dedicadas llegan por el secreto cifrado.

## Rutas de archivos

| Recurso | Ruta |
|---|---|
| Registro de buckets y helpers | `scripts/lib/minio.sh` |
| Aprovisionamiento idempotente | `scripts/storage/ensure-bucket.sh` |
| Respaldo / restauración | `scripts/storage/backup-images.sh`, `scripts/storage/restore-images.sh` |
| Invocación en deploy / destroy | `scripts/deploy/deploy.sh`, `scripts/cluster/destroy.sh` |
| Env S3 de account-api | `kubernetes/base/account-api/deployment.yaml` |
| Volumen MinIO (base, PVC) | `kubernetes/base/platform/minio.yaml` |
| NetworkPolicy puerto 9000 | `kubernetes/base/platform/network-policies.yaml` |
| Secretos Minikube | `kubernetes/overlays/minikube/resources/secrets.yaml` |
| Secretos Hostinger | `kubernetes/overlays/hostinger/secrets.placeholder.yaml` → `secrets.enc.yaml` |
| Carpeta local de productos | `media/images` |
| Carpeta local de tienda | `media/shop-images` |
| Documentación manual | `docs/shop-images.md` (y referencias en `docs/secrets.md`, `docs/product-images.md`, `docs/stack.md`, `scripts/README.md`) |

No hay cambios de Terraform en este corte: PVC y secretos viven en Kustomize. Si un cambio futuro lo requiriera, se respetarían `/terraform-style-guide` y `/terraform-module-library`.
