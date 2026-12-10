# Plan 007 — Bucket y credenciales de imágenes de tienda (`shop-images`)

## Resumen

Aprovisionar en MinIO el bucket `shop-images`, su política de mínimo privilegio `shop-images-rw` y unas credenciales dedicadas distintas de las raíz, y cablearlas a `account-api` para que pueda guardar y servir el logo de tienda. El bucket se mantiene separado de `product-images` (objetos, política y respaldo independientes) y se crea de forma idempotente con el mecanismo que ya usa el repositorio (`kubectl port-forward` + `mc`), reutilizando MinIO y el puerto 9000 que la NetworkPolicy ya permite. Las credenciales viven en `app-secrets` como `shop-images-access-key`/`shop-images-secret-key`: valores de desarrollo en Minikube y material cifrado con SOPS en Hostinger. El respaldo y la restauración se generalizan para operar por bucket: `shop-images` entra tanto en los comandos manuales como en el ciclo de vida automático del clúster (respaldo al destruir y restauración de faltantes al desplegar) y se guarda en la carpeta local separada `media/shop-images`, distinta de `media/images` de productos. La configuración manual se documenta en `docs/`. No hay cambios de Terraform ni de CI/CD.

## Decisiones de diseño

- **Registro declarativo de buckets.** En lugar de duplicar el script por bucket, se define una única lista de buckets con su política, nombres de clave y carpeta local. El aprovisionamiento y el respaldo/restauración iteran esa lista, así `product-images` y `shop-images` comparten lógica y mantienen objetos separados.
- **Respaldo y restauración por bucket.** Cada bucket tiene su propia carpeta local (`media/images` para productos, `media/shop-images` para tienda). Los objetos de buckets distintos nunca se mezclan y la restauración solo toca el bucket que corresponde a cada carpeta.
- **Ciclo de vida automático.** El respaldo y la restauración no se limitan a los comandos manuales: el respaldo corre, best effort, antes de destruir el perfil de Minikube; la restauración de faltantes corre durante el despliegue, después de aprovisionar los buckets y sin sobrescribir lo existente.
- **Credenciales dedicadas.** Se reutiliza el patrón de `product-images`: usuario de MinIO por aplicación, credenciales en `app-secrets`, valores de desarrollo en Minikube y placeholder `REPLACE_ME` más cifrado SOPS en Hostinger. Nunca se reutilizan `minio-root-*`.
- **Sin Terraform.** MinIO, PVC, políticas y secretos viven en Kustomize y scripts; `make validate` igualmente comprueba `terraform fmt`/`terraform validate`.

## Estado de partida

- `MinIO` corre en `kubernetes/base/platform/minio.yaml`: Service `minio` (puerto `api/9000`) y StatefulSet `minio` en el namespace `platform`, con datos en `volumeClaimTemplates` (PVC). No hay que aprovisionar MinIO ni cambiar su volumen.
- La NetworkPolicy `platform-ingress` (`kubernetes/base/platform/network-policies.yaml`) ya permite TCP `9000` desde el namespace `apps` hacia `platform`; no se abren puertos nuevos.
- Existe el patrón del bucket `product-images` en `scripts/storage/ensure-bucket.sh`, `scripts/storage/backup-images.sh`, `scripts/storage/restore-images.sh` y `scripts/lib/minio.sh`, con los targets `backup-images`/`restore-images` del `Makefile`. Hoy el script y las variables están acoplados a un solo bucket (`MINIO_BUCKET`/`PRODUCT_IMAGES_BUCKET` y la política `product-images-rw` embebida).
- `account-api` (`kubernetes/base/account-api/deployment.yaml`) no tiene variables S3; `catalog-api` sí las tiene para `product-images` y sirve de patrón de cableado base.
- Secretos por overlay: `app-secrets` de Minikube en `kubernetes/overlays/minikube/resources/secrets.yaml`; placeholder de Hostinger en `kubernetes/overlays/hostinger/secrets.placeholder.yaml`; secreto cifrado `kubernetes/overlays/hostinger/secrets.enc.yaml` (SOPS). Hoy contienen las claves de `product-images`, no las de `shop-images`.
- `scripts/checks/consistency.py` valida que cada `secretKeyRef` de `base` exista en `secrets.placeholder.yaml` de Hostinger; las claves nuevas de la base deben añadirse al placeholder o `make consistency` falla.
- `scripts/checks/secret-hygiene.sh` solo admite `stringData:` en claro en el overlay Minikube y en `secrets.placeholder.yaml`; el resto de secretos deben estar cifrados.
- `scripts/cluster/destroy.sh` respalda imágenes antes de borrar el perfil y `scripts/deploy/deploy.sh` ejecuta `ensure-bucket.sh` y restaura los faltantes. Ambos hooks se extienden para cubrir los dos buckets.

## Alcance y límites

**En alcance (repositorio `infra`):**
- Definición común y aprovisionamiento idempotente de `shop-images`: bucket, política `shop-images-rw` y usuario dedicado.
- Generalización del aprovisionamiento y del respaldo/restauración para operar por bucket sin duplicar lógica.
- Claves `shop-images-access-key`/`shop-images-secret-key` en `app-secrets` (Minikube) y en el placeholder más el secreto cifrado (Hostinger).
- Variables S3 de `account-api` en la base: `S3_ENDPOINT`, `S3_BUCKET=shop-images`, `S3_ACCESS_KEY`, `S3_SECRET_KEY`.
- Inclusión de `shop-images` en los comandos manuales y en el respaldo/restauración automáticos del ciclo de vida, con carpeta local separada `media/shop-images`.
- Documentación manual en `docs/` (nuevo `docs/shop-images.md`) y actualización de referencias (`docs/secrets.md`, `docs/product-images.md`, `docs/stack.md`, `scripts/README.md`).
- Validación con `make verify` y verificación operativa en Minikube cuando esté disponible.

**Fuera de alcance (respeta la spec):**
- Contrato de tienda (`logoUrl`, endpoints) y lógica de subida/borrado/validación/servido en `account-api`.
- Interfaces de `panel-web`/`client-web`, temas, contraste WCAG y preview.
- Formatos, tamaños máximos o validaciones del logo.
- Aprovisionar MinIO o modificar la NetworkPolicy del puerto 9000.
- Cambiar bucket, política o credenciales de `product-images`.
- Fijar el valor real de las credenciales de producción o exponer el bucket para lectura pública.
- Replicar respaldos a un proveedor externo.

## Skills y convenciones a respetar

- **k8s-manifest-generator / base+overlay:** las variables S3 de `account-api` van en `kubernetes/base`; los overlays solo cambian el material del secreto. No se duplican manifiestos completos entre Minikube y Hostinger. Se conservan probes, límites, `readOnlyRootFilesystem`, `runAsNonRoot` y la postura de seguridad existentes.
- **k8s-custom-good-practices:** el `Makefile` delega en `scripts/`; los scripts se agrupan por dominio y reutilizan `scripts/lib/` (`common.sh`, `kube.sh`, `minio.sh`). La lógica de buckets vive en `scripts/lib/minio.sh`, no en el `Makefile`, y los parches de Minikube se mantienen por proyecto.
- **secrets-management / `docs/secrets.md`:** Minikube usa valores de desarrollo; Hostinger usa `secrets.placeholder.yaml` → `scripts/secrets/encrypt.sh` → `secrets.enc.yaml`. Nunca se confirman credenciales de producción en claro ni la clave age privada. Las credenciales de tienda son dedicadas y distintas de `minio-root-*`.
- **deployment-pipeline-design / `docs/ci-cd.md`:** no hay cambio de pipeline. El secreto cifrado se aplica antes del overlay; las claves nuevas viajan dentro de `app-secrets`. El gate de calidad es `make verify` (validate + lint + policy + consistency).
- **terraform-style-guide / terraform-module-library:** no hay cambios Terraform en este corte; se deja constancia de la decisión.

## Desglose técnico por RF

### 1. Registro declarativo y aprovisionamiento idempotente (RF-1, RF-2, RF-3, RF-4, RF-5, RF-11, RF-12, RF-13, RF-21, RF-23, RF-25)

1. En `scripts/lib/minio.sh`, añadir un registro de buckets con una entrada por bucket: nombre, política, clave de acceso, clave secreta y carpeta local. Añadir `shop-images` con política `shop-images-rw` y dejar intacta la entrada de `product-images` (RF-1, RF-2, RF-23). Exponer funciones auxiliares (por ejemplo `minio_buckets`, `minio_policy_for`, `minio_access_key_name`, `minio_secret_key_name`, `minio_dir_for`) para que el resto de scripts iteren sin duplicar nombres.
2. Generalizar `scripts/storage/ensure-bucket.sh` para iterar el registro y, por cada bucket:
   - Abrir un único port-forward y usar el alias `friendly` con las credenciales raíz de `platform-secrets` solo para administración (`minio_forward`).
   - Crear el bucket con `mc mb --ignore-existing` (RF-1, RF-11, RF-12).
   - Generar el JSON de política a partir del nombre del bucket, con `s3:GetBucketLocation`/`s3:ListBucket` sobre `arn:aws:s3:::<bucket>` y `s3:PutObject`/`s3:GetObject`/`s3:DeleteObject` sobre `arn:aws:s3:::<bucket>/*`, de modo que `shop-images-rw` quede limitada a `shop-images` (RF-3, RF-4).
   - Crear o reemplazar la política de forma idempotente (`mc admin policy info` → `remove` + `create`, o `create` si falta) sin fallar al repetir (RF-12).
   - Leer las claves dedicadas de `app-secrets` por sus nombres y crear el usuario con `mc admin user add` solo si `mc admin user info` falla, para luego adjuntar la política con `mc admin policy attach` (idempotente) (RF-5, RF-12, RF-25).
3. Mantener la compatibilidad: ejecutar `ensure-bucket.sh` sin argumentos aprovisiona todos los buckets del registro, incluidos `product-images` y `shop-images`, sin alterar el comportamiento idempotente actual (RF-2, RF-23).
4. Si faltan las claves dedicadas de un bucket en `app-secrets`, no inventar valores: registrar el aviso, dejar bucket y política listos y continuar con los demás buckets (RF-13, RF-25).
5. No configurar políticas anónimas sobre `shop-images` (RF-21); la verificación de acceso privado se detalla en §5.

### 2. Credenciales dedicadas en `app-secrets` (RF-6, RF-9, RF-10, RF-20, RF-25, RF-26)

1. **Minikube:** en `kubernetes/overlays/minikube/resources/secrets.yaml`, dentro de `app-secrets`, añadir `shop-images-access-key` y `shop-images-secret-key` con valores de desarrollo no productivos, análogos al patrón de `product-images` (RF-6, RF-9, RF-10, RF-25).
2. **Hostinger:** en `kubernetes/overlays/hostinger/secrets.placeholder.yaml`, dentro de `app-secrets`, añadir ambas claves con `REPLACE_ME` (RF-6, RF-26). El operador las sustituye por valores reales y re-cifra con `AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh`, regenerando `kubernetes/overlays/hostinger/secrets.enc.yaml`.
3. Confirmar que `secrets.enc.yaml` incluya las dos claves nuevas tras el re-cifrado; sin ese paso Hostinger no entrega las credenciales de tienda (RF-20, RF-26).
4. No añadir estas claves a `platform-secrets`: esas siguen siendo raíz y solo para administración. No reutilizar `minio-root-*` como credencial de la aplicación (RF-5, RF-25).
5. Verificar que las claves existan en el placeholder para que `scripts/checks/consistency.py` resuelva los `secretKeyRef` de la base (RF-6, RF-26). Las credenciales reales nunca se versionan en claro (RF-25); `scripts/checks/secret-hygiene.sh` debe seguir en verde.

### 3. Cableado S3 de `account-api` en la base (RF-7, RF-8, RF-9, RF-10, RF-23)

1. En `kubernetes/base/account-api/deployment.yaml`, añadir al contenedor `account-api`:
   - `S3_ENDPOINT=http://minio.platform.svc.cluster.local:9000` (RF-7).
   - `S3_BUCKET=shop-images` (RF-8).
   - `S3_ACCESS_KEY` ← `secretKeyRef` `app-secrets`/`shop-images-access-key` (RF-9).
   - `S3_SECRET_KEY` ← `secretKeyRef` `app-secrets`/`shop-images-secret-key` (RF-10).
2. Usar los mismos DNS internos en Minikube y Hostinger; no hay `S3_*` en patches de overlay, solo cambia el material del secreto (RF-23). Mantener endpoint y bucket inline (no son secretos) y las claves por `secretKeyRef` (RF-25).
3. No duplicar las variables en los overlays ni introducir credenciales literales. `account-api` solo consume la configuración; la lógica de logos queda en su repositorio propietario (fuera de alcance).

### 4. Respaldo y restauración por bucket (RF-14, RF-15, RF-16, RF-17, RF-18, RF-19)

1. Generalizar `scripts/storage/backup-images.sh` para iterar el registro de buckets: por cada bucket, resolver su carpeta local con la función del registro (`media/images` para `product-images`, `media/shop-images` para `shop-images`), crear la carpeta con `mkdir -p` y ejecutar `mc mirror --overwrite "friendly/<bucket>" "<carpeta>"` reutilizando un solo `minio_forward` (RF-17, RF-19, RF-23). Mantener las variables `PRODUCT_IMAGES_DIR` y `PRODUCT_IMAGES_BUCKET` y añadir `SHOP_IMAGES_DIR` y `SHOP_IMAGES_BUCKET` como overrides.
2. Generalizar `scripts/storage/restore-images.sh` para iterar el registro: por cada bucket, si su carpeta local no existe, omitirlo con aviso y continuar; si existe, ejecutar `mc mb --ignore-existing` y `mc mirror` respetando `RESTORE_OVERWRITE` (por defecto sobrescribe; con `RESTORE_OVERWRITE=0` solo copia faltantes) (RF-18, RF-19).
3. **Comandos manuales:** `make backup-images` y `make restore-images` siguen llamando a esos scripts, que ahora cubren ambos buckets sin duplicar lógica (RF-14, RF-17, RF-18).
4. **Respaldo en el ciclo de vida:** `scripts/cluster/destroy.sh` invoca `backup-images.sh` antes de `minikube delete` cuando el perfil está `Running`, de forma best effort (nunca bloquea el destroy). Como el script cubre ambos buckets, `shop-images` se respalda en `media/shop-images` (RF-15, RF-19).
5. **Restauración en el ciclo de vida:** `scripts/deploy/deploy.sh`, tras `ensure-bucket.sh` y con MinIO listo, ejecuta `restore-images.sh` con `RESTORE_OVERWRITE=0` cuando existe al menos una carpeta local (o siempre, ya que el script omite carpetas ausentes), de modo que recrear el entorno restaura los objetos faltantes de `shop-images` sin sobrescribir los nuevos (RF-16, RF-19).
6. **Hostinger:** no se usa carpeta local; los objetos viven en el PVC de MinIO (`volumeClaimTemplates` de la base, sin cambios) y las credenciales dedicadas llegan por el secreto cifrado (§2) (RF-20).

### 5. Política de red y acceso a MinIO (RF-21, RF-22)

1. Verificar que `platform-ingress` siga permitiendo TCP `9000` desde `apps`; no modificar la NetworkPolicy (RF-22). Criterio: `kustomize build` de ambos overlays conserva la regla.
2. No abrir puertos nuevos ni exponer MinIO fuera del clúster para el acceso de la aplicación (RF-22).
3. No conceder lectura pública al bucket: no establecer políticas anónimas; verificar con `mc anonymous get friendly/shop-images` que no haya acceso público y documentar la comprobación (RF-21).

### 6. Documentación manual en `docs/` (RF-2, RF-13, RF-19, RF-21, RF-22, RF-23, RF-24, RF-25, RF-26)

1. Crear **`docs/shop-images.md`** (paralelo a `docs/product-images.md`) con:
   - Bucket `shop-images` y su separación de `product-images` (RF-2).
   - Política `shop-images-rw` con el JSON acotado exclusivamente al bucket y el procedimiento manual equivalente en Hostinger con `mc` (alias, `mc mb`, `mc admin policy create/attach`, `mc admin user add`) (RF-3, RF-4).
   - Credenciales dedicadas `shop-images-access-key`/`shop-images-secret-key` en `app-secrets`: valores de desarrollo en Minikube y flujo `REPLACE_ME` → SOPS → `secrets.enc.yaml` en Hostinger; nunca credenciales raíz (RF-6, RF-9, RF-26).
   - Comportamiento si faltan credenciales: el script no inventa valores y el operador las completa según el documento (RF-13, RF-25).
   - Respaldo y restauración: comandos manuales, carpeta local `media/shop-images` separada de `media/images`, y respaldo/restauración automáticos del ciclo de vida (al destruir y al desplegar) (RF-14, RF-15, RF-16, RF-17, RF-18, RF-19).
   - Variables S3 que recibe `account-api` y verificación (env del pod, `mc ls`, acceso anónimo denegado, puerto 9000 existente) (RF-7, RF-8, RF-9, RF-10, RF-21, RF-22).
   - Paridad Minikube/Hostinger desde la definición común (RF-20, RF-23).
2. Actualizar `docs/secrets.md` para incluir las claves de tienda en el flujo de placeholder y re-cifrado SOPS (sin valores reales) (RF-26).
3. Actualizar `docs/product-images.md` para indicar que el aprovisionamiento y el respaldo operan por bucket, que `shop-images` se respalda en `media/shop-images` y que su detalle vive en `docs/shop-images.md` (RF-2, RF-19, RF-23).
4. Actualizar las tablas de referencia de `scripts/README.md` y `docs/stack.md` para mencionar ambos buckets y las carpetas separadas (RF-23, RF-24).

### 7. Validación y verificación (todos los RF)

1. `make verify` (que ejecuta `validate`, `lint`, `policy` y `consistency`) tras los cambios: `consistency` debe ver las claves nuevas en el placeholder de Hostinger y `validate` debe renderizar ambos overlays con los cuatro `S3_*` de `account-api`.
2. Con Minikube disponible: `make deploy` dispara el aprovisionamiento, `kubectl -n platform exec minio-0 -- mc ls local/shop-images` o `mc ls friendly/shop-images` lista el bucket, y `product-images` sigue existiendo sin cambios.
3. Ejecutar `ensure-bucket.sh` dos veces seguidas y confirmar que no duplica buckets, políticas ni usuarios y no falla (RF-11, RF-12).
4. Comprobar el env del pod `account-api` (`S3_ENDPOINT`, `S3_BUCKET=shop-images`, `S3_ACCESS_KEY` y `S3_SECRET_KEY` por `secretKeyRef`) (RF-7 … RF-10).
5. Probar mínimo privilegio: con las credenciales de tienda, escribir/leer/borrar en `shop-images` debe funcionar y el acceso a `product-images` debe ser denegado (y viceversa) (RF-2, RF-3, RF-4, RF-5).
6. Confirmar que `mc anonymous get` no muestra acceso público a `shop-images` (RF-21) y que no hay puertos nuevos en la NetworkPolicy (RF-22).
7. Probar el round-trip: `make backup-images` copia ambos buckets a `media/images` y `media/shop-images`; `make destroy` respalda antes de borrar; `make deploy` restaura los faltantes de ambos sin sobrescribir (RF-14 … RF-19).
8. `git grep`/higiene de secretos: las credenciales reales no aparecen en claro; `scripts/checks/secret-hygiene.sh` sigue en verde (RF-25).

## Mapa RF → trabajo

| RF | Piezas del plan |
|---|---|
| RF-1 | §1 registro y bucket `shop-images`, §7 |
| RF-2 | §1 registro por bucket, §6 documentación, §7 mínimo privilegio |
| RF-3 | §1 política `shop-images-rw` generada por bucket, §6 JSON manual |
| RF-4 | §1 acciones sobre `<bucket>`/`<bucket>/*`, §7 |
| RF-5 | §1 usuario dedicado con credenciales de `app-secrets`, §2 sin `minio-root-*` |
| RF-6 | §2 claves en `app-secrets` (Minikube y placeholder/enc) |
| RF-7 | §3 `S3_ENDPOINT` en la base |
| RF-8 | §3 `S3_BUCKET=shop-images` en la base |
| RF-9 | §3 `S3_ACCESS_KEY` ← `shop-images-access-key`, §2 |
| RF-10 | §3 `S3_SECRET_KEY` ← `shop-images-secret-key`, §2 |
| RF-11 | §1 aprovisionamiento idempotente, §7 ejecución repetida |
| RF-12 | §1 `--ignore-existing` y comprobaciones de política/usuario, §7 |
| RF-13 | §1 no inventar credenciales, §6 documentación |
| RF-14 | §4 scripts manuales que cubren ambos buckets |
| RF-15 | §4 `destroy.sh` respalda antes de borrar |
| RF-16 | §4 `deploy.sh` restaura faltantes con `RESTORE_OVERWRITE=0` |
| RF-17 | §4 `backup-images.sh` `mc mirror` bucket → carpeta |
| RF-18 | §4 `restore-images.sh` carpeta → bucket |
| RF-19 | §1/§4 carpeta `media/shop-images` separada de `media/images`, §6 |
| RF-20 | §2/§4 PVC de MinIO + secreto cifrado |
| RF-21 | §1/§5 sin política anónima; verificación `mc anonymous get` |
| RF-22 | §5 verificar `platform-ingress` puerto 9000, sin cambios |
| RF-23 | §1 registro común, §3 base/overlay, §6 paridad documentada |
| RF-24 | §6 nuevo `docs/shop-images.md` y referencias |
| RF-25 | §1/§2/§3 `secretKeyRef`, §7 higiene de secretos |
| RF-26 | §2 placeholder + `secrets.enc.yaml` vía SOPS, §6 |
| Todos (validación) | §7 `make verify` y verificación operativa |

## Criterios de verificación

- Existe `shop-images` con política `shop-images-rw` y usuario dedicado; `ensure-bucket.sh` repetido dos veces no duplica ni falla.
- La política `shop-images-rw` solo referencia `arn:aws:s3:::shop-images` y `arn:aws:s3:::shop-images/*`; las credenciales de tienda no acceden a `product-images`.
- Las credenciales de tienda son dedicadas (distintas de `minio-root-*`) y provienen de `app-secrets`.
- Pod `account-api`: `S3_ENDPOINT=http://minio.platform.svc.cluster.local:9000`, `S3_BUCKET=shop-images`, `S3_ACCESS_KEY`/`S3_SECRET_KEY` por `secretKeyRef`; sin credenciales literales.
- `app-secrets` de Minikube y `secrets.placeholder.yaml` de Hostinger contienen `shop-images-access-key`/`shop-images-secret-key`; `secrets.enc.yaml` las incluye cifradas tras el re-cifrado.
- `make backup-images` copia `shop-images` a `media/shop-images` y `product-images` a `media/images`, sin mezclar objetos; `make restore-images` los devuelve a sus buckets.
- `make destroy` respalda ambos buckets antes de borrar y `make deploy` restaura los faltantes de ambos sin sobrescribir los existentes.
- `mc anonymous get` no muestra acceso público a `shop-images`; `platform-ingress` conserva el puerto 9000 desde `apps` sin puertos nuevos.
- `docs/shop-images.md` describe bucket, política, credenciales, respaldo/restauración (manual y automático), carpeta `media/shop-images` y verificación; `docs/secrets.md`, `docs/product-images.md` y las tablas de referencia quedan actualizadas.
- `make verify` en verde; `scripts/checks/secret-hygiene.sh` sin material sensible en claro.

## Notas

- Las dos decisiones resueltas de la spec quedan incorporadas: `shop-images` entra en el ciclo de vida automático y su respaldo local vive en `media/shop-images`.
- Se reutiliza el patrón existente (`port-forward` + `mc`, root solo para administración) y no se duplican scripts ni manifiestos completos entre entornos.
- No hay cambios de Terraform ni de CI/CD; `make verify` es el gate y el secreto cifrado se aplica antes del overlay como ya ocurre.
- El bucket es privado: no se configura acceso anónimo y se verifica explícitamente.
- La lógica de logos y el contrato de tienda permanecen en `account-api` y fuera de este repositorio.
