# Tareas 007 — Bucket y credenciales de imágenes de tienda (`shop-images`)

Ordenadas por dependencia. Cada tarea ~20–30 min. Solo toca `infra`; no implementa lógica de logos en las aplicaciones ni toca Terraform.

## Registro y aprovisionamiento

- [x] **T1. Definir el registro declarativo de buckets en `scripts/lib/minio.sh`**
  - Cubierta: RF-1, RF-2, RF-23
  - Añadir una lista de buckets (`product-images`, `shop-images`) con su política, nombre de clave de acceso, nombre de clave secreta y carpeta local, y funciones auxiliares (`minio_buckets`, `minio_policy_for`, `minio_access_key_name`, `minio_secret_key_name`, `minio_dir_for`). `shop-images` usa política `shop-images-rw` y carpeta `media/shop-images`; `product-images` conserva `product-images-rw` y `media/images`.
  - Done when: `bash -n scripts/lib/minio.sh` pasa y las funciones devuelven los valores de ambos buckets sin duplicar nombres en otros scripts.

- [x] **T2. Generalizar `ensure-bucket.sh` para iterar buckets y generar la política por bucket**
  - Cubierta: RF-1, RF-2, RF-3, RF-4, RF-11, RF-12, RF-21, RF-23
  - Reemplazar el bloque acoplado a `product-images` por un bucle sobre el registro: `mc mb --ignore-existing`, JSON de política generado a partir del nombre del bucket (ListBucket/GetBucketLocation y PutObject/GetObject/DeleteObject acotados a `arn:aws:s3:::<bucket>` y `.../*`), `mc admin policy remove`+`create` idempotente, y sin políticas anónimas.
  - Done when: ejecutar `ensure-bucket.sh` crea `product-images` y `shop-images` con sus políticas acotadas, y repetirlo no duplica ni falla.

- [x] **T3. Crear el usuario dedicado por bucket sin inventar credenciales**
  - Cubierta: RF-5, RF-12, RF-13, RF-25
  - En el mismo bucle, leer `shop-images-access-key`/`shop-images-secret-key` (y las de `product-images`) de `app-secrets`; si faltan, avisar y continuar sin crear usuario; si existen, `mc admin user add` solo cuando falta y `mc admin policy attach` idempotente. Nunca usar `minio-root-*` como credencial de aplicación.
  - Done when: repetir el script no duplica usuarios, y con claves ausentes el bucket y la política quedan listos sin inventar valores.

## Respaldo y restauración

- [x] **T4. Generalizar `backup-images.sh` con carpeta separada por bucket**
  - Cubierta: RF-14, RF-17, RF-19, RF-23
  - Iterar el registro con un solo `minio_forward`: por bucket, `mkdir -p` de su carpeta (`media/images` o `media/shop-images`) y `mc mirror --overwrite friendly/<bucket> <carpeta>`. Añadir `SHOP_IMAGES_DIR`/`SHOP_IMAGES_BUCKET` como overrides junto a las variables de productos.
  - Done when: `make backup-images` copia los objetos de tienda a `media/shop-images` y los de producto a `media/images`, sin mezclarlos.

- [x] **T5. Generalizar `restore-images.sh` por bucket respetando `RESTORE_OVERWRITE`**
  - Cubierta: RF-14, RF-18, RF-19
  - Iterar el registro: omitir con aviso los buckets cuya carpeta no exista; para los existentes, `mc mb --ignore-existing` y `mc mirror` respetando `RESTORE_OVERWRITE` (por defecto sobrescribe; `0` solo faltantes).
  - Done when: `make restore-images` devuelve `shop-images` y `product-images` a sus buckets y con `RESTORE_OVERWRITE=0` no sobrescribe objetos existentes.

- [x] **T6. Respaldo automático al destruir**
  - Cubierta: RF-15, RF-19
  - En `scripts/cluster/destroy.sh`, mantener la invocación best effort de `backup-images.sh` antes de `minikube delete` cuando el perfil está `Running`; como el script ya cubre ambos buckets, `shop-images` se respalda en `media/shop-images` sin bloquear el borrado.
  - Done when: `make destroy` con el perfil activo deja copia de tienda en `media/shop-images`, y si el perfil no corre, el destroy continúa.

- [x] **T7. Restauración automática de faltantes al desplegar**
  - Cubierta: RF-16, RF-19
  - En `scripts/deploy/deploy.sh`, tras `ensure-bucket.sh` y con MinIO listo, ejecutar `restore-images.sh` con `RESTORE_OVERWRITE=0` (el script omite carpetas ausentes), preservando el orden actual.
  - Done when: recrear el entorno (`make destroy` → `make minikube-create` → `make deploy`) restaura los faltantes de `shop-images` sin sobrescribir objetos nuevos.

## Secretos

- [x] **T8. Declarar credenciales de desarrollo en el secreto Minikube**
  - Cubierta: RF-6, RF-9, RF-10, RF-25
  - En `kubernetes/overlays/minikube/resources/secrets.yaml`, dentro de `app-secrets`, añadir `shop-images-access-key` y `shop-images-secret-key` con valores solo de laboratorio, alineados con el registro; sin reutilizar `minio-root-*`.
  - Done when: `app-secrets` de Minikube contiene ambas claves y el aprovisionamiento crea el usuario de tienda.

- [x] **T9. Declarar placeholders y re-cifrar el secreto de Hostinger**
  - Cubierta: RF-6, RF-20, RF-25, RF-26
  - En `kubernetes/overlays/hostinger/secrets.placeholder.yaml`, dentro de `app-secrets`, añadir ambas claves con `REPLACE_ME`. Documentar/realizar el re-cifrado con `AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh` para que `secrets.enc.yaml` incluya las claves; no versionar credenciales reales en claro.
  - Done when: el placeholder tiene ambas claves como `REPLACE_ME`, `secrets.enc.yaml` las incluye cifradas y `scripts/checks/secret-hygiene.sh` sigue en verde.

## Cableado de account-api

- [x] **T10. Inyectar las variables S3 de tienda en `account-api`**
  - Cubierta: RF-7, RF-8, RF-9, RF-10, RF-23, RF-25
  - En `kubernetes/base/account-api/deployment.yaml`, añadir `S3_ENDPOINT=http://minio.platform.svc.cluster.local:9000`, `S3_BUCKET=shop-images`, `S3_ACCESS_KEY` ← `secretKeyRef` `app-secrets/shop-images-access-key` y `S3_SECRET_KEY` ← `secretKeyRef` `app-secrets/shop-images-secret-key`, sin valores literales.
  - Done when: `kustomize build` de ambos overlays muestra las cuatro variables y las claves llegan por `secretKeyRef`.

## Red y acceso

- [x] **T11. Verificar NetworkPolicy y acceso privado**
  - Cubierta: RF-21, RF-22
  - Confirmar que `platform-ingress` mantiene TCP `9000` desde `apps` sin cambios y que `mc anonymous get friendly/shop-images` no muestra acceso público; no abrir puertos nuevos.
  - Done when: ambos overlays conservan la regla del puerto 9000 y `shop-images` no tiene política anónima.

## Documentación

- [x] **T12. Escribir `docs/shop-images.md`**
  - Cubierta: RF-2, RF-3, RF-4, RF-13, RF-14, RF-15, RF-16, RF-17, RF-18, RF-19, RF-21, RF-22, RF-23, RF-24
  - Documentar bucket y separación de `product-images`, política `shop-images-rw` con su JSON y el procedimiento manual `mc` para Hostinger, credenciales dedicadas y flujo SOPS, comportamiento si faltan credenciales, comandos manuales y ciclo de vida automático, carpeta `media/shop-images` separada de `media/images`, variables S3 de `account-api` y verificación (env, `mc ls`, acceso anónimo denegado, puerto 9000).
  - Done when: `docs/shop-images.md` permite reproducir la configuración sin adivinar valores y enlaza con `docs/secrets.md` y `docs/product-images.md`.

- [x] **T13. Actualizar referencias de documentación**
  - Cubierta: RF-2, RF-19, RF-23, RF-24, RF-26
  - Actualizar `docs/secrets.md` (claves de tienda y re-cifrado), `docs/product-images.md` (scripts por bucket, `shop-images` en `media/shop-images` y enlace a `docs/shop-images.md`), `docs/stack.md` y `scripts/README.md` (tablas de referencia con ambos buckets).
  - Done when: las tablas y guías mencionan `shop-images` y las carpetas separadas, sin credenciales en claro.

## Validación

- [x] **T14. Validar con `make verify` e higiene de secretos**
  - Cubierta: todos los RF (integridad)
  - Ejecutar `make verify` (validate + lint + policy + consistency); `consistency` debe ver las claves nuevas en el placeholder y `validate` debe renderizar ambos overlays con los cuatro `S3_*`. Confirmar que no hay credenciales reales en claro.
  - Done when: `make verify` termina en verde y `scripts/checks/secret-hygiene.sh` no reporta material sensible.

- [ ] **T15. Verificación operativa en Minikube (si está disponible)**
  - Cubierta: RF-1, RF-2, RF-5, RF-11, RF-12, RF-14, RF-17, RF-18, RF-19
  - Con Minikube arriba: comprobar `mc ls friendly/shop-images`, inspeccionar el env `S3_*` del pod `account-api`, escribir/leer/borrar en `shop-images` y confirmar que `product-images` queda denegado, y probar el round-trip `make backup-images` → `media/shop-images` → `make restore-images`. Dejar constancia si el clúster no está disponible y diferir solo esta verificación operativa.
  - Done when: bucket, política, credenciales, env, mínimo privilegio y round-trip de tienda quedan comprobados (o su verificación operativa queda explícitamente diferida).

## Mapa RF → tareas

| RF | Tareas |
|---|---|
| RF-1 | T1, T2, T15 |
| RF-2 | T1, T2, T12, T13, T15 |
| RF-3 | T2, T12 |
| RF-4 | T2, T12 |
| RF-5 | T3, T15 |
| RF-6 | T8, T9 |
| RF-7 | T10 |
| RF-8 | T10 |
| RF-9 | T8, T10 |
| RF-10 | T8, T10 |
| RF-11 | T2, T15 |
| RF-12 | T2, T3, T15 |
| RF-13 | T3, T12 |
| RF-14 | T4, T5, T12, T15 |
| RF-15 | T6, T12 |
| RF-16 | T7, T12 |
| RF-17 | T4, T12, T15 |
| RF-18 | T5, T12, T15 |
| RF-19 | T4, T5, T6, T7, T12, T13, T15 |
| RF-20 | T9, T12 |
| RF-21 | T2, T11, T12 |
| RF-22 | T11, T12 |
| RF-23 | T1, T4, T10, T12, T13 |
| RF-24 | T12, T13 |
| RF-25 | T3, T8, T9, T10, T14 |
| RF-26 | T9, T13 |
| Todos (validación) | T14 |
