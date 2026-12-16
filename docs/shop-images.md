# Shop Images Storage

MinIO stores the shop logos (the image the seller uploads to customize the storefront) in the
`shop-images` bucket. This document covers the manual configuration that is not generated from
code: the bucket, the least-privilege policy, the dedicated credentials, the local backup folder
and the backup/restore lifecycle.

Related documents: [`product-images.md`](product-images.md), [`secrets.md`](secrets.md),
[`hostinger.md`](hostinger.md), [`backups.md`](backups.md).

The wiring lives in `kubernetes/base` (env and ConfigMap); the overlays only change the secret
material.

| Piece | Value |
|-------|-------|
| Bucket | `shop-images` |
| Policy | `shop-images-rw` (least privilege, scoped to the bucket) |
| Dedicated credentials | `shop-images-access-key` / `shop-images-secret-key` in `app-secrets` |
| account-api env | `S3_ENDPOINT`, `S3_BUCKET=shop-images`, `S3_ACCESS_KEY`, `S3_SECRET_KEY` |
| NetworkPolicy | `platform-ingress` allows TCP `9000` from `apps` to MinIO (already in base) |
| Local backup folder (Minikube) | `media/shop-images` |

## Bucket and separation from product-images

`shop-images` and `product-images` are independent buckets:

- Different objects: the shop logo never lives in `product-images` and product photos never live
  in `shop-images`, even if two objects share the same name.
- Different policies: `shop-images-rw` only grants access to `shop-images`; `product-images-rw`
  only grants access to `product-images`.
- Different dedicated users: `shop-images-*` and `product-images-*` come from `app-secrets` and
  are never the MinIO root credentials (`minio-root-*` in `platform-secrets`).
- Different backup folders: `media/shop-images` (shop) and `media/images` (products).

The declarative bucket registry lives in `scripts/lib/minio.sh`: each bucket declares its policy,
the `app-secrets` keys that hold its credentials and its local folder. The provisioning and
backup/restore scripts iterate that registry, so both environments share one definition.

## Bucket and least-privilege policy

The bucket is `shop-images`. The dedicated user gets only the `shop-images-rw` policy:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": ["s3:GetBucketLocation", "s3:ListBucket"],
      "Resource": ["arn:aws:s3:::shop-images"]
    },
    {
      "Effect": "Allow",
      "Action": ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"],
      "Resource": ["arn:aws:s3:::shop-images/*"]
    }
  ]
}
```

The policy grants list/read/write/delete only over `shop-images`; it has no statement over any
other bucket. There is no anonymous (public) policy: the bucket is private and is never exposed
for anonymous read.

The dedicated credentials are **not** the MinIO root credentials, which stay only in
`platform-secrets` for administration.

## Missing bucket or credentials

Following the spec, nothing is invented:

- If the bucket does not exist, `scripts/storage/ensure-bucket.sh` creates it on deploy (Minikube)
  and `scripts/deploy/hostinger-deploy.sh` runs the same provisioning over the cluster before
  resuming the applications (Hostinger).
- If `shop-images-access-key` / `shop-images-secret-key` are missing from `app-secrets`,
  `ensure-bucket.sh` creates the bucket and policy, warns, and continues **without** inventing
  credentials. account-api will not receive valid S3 credentials until the operator sets them and
  reruns the script.

## Provisioning

`ensure-bucket.sh` iterates the registry, so one run provisions both `product-images` and
`shop-images`. For each bucket it creates the bucket (`mc mb --ignore-existing`), generates a
policy scoped to the bucket, recreates the policy idempotently, and adds the dedicated user only
when it is missing. Repeating the script never duplicates buckets, policies or users and never
fails.

### Minikube: idempotent script

`make deploy` calls `scripts/storage/ensure-bucket.sh` automatically after MinIO is ready. It
opens a temporary port-forward (`MINIO_FORWARD_PORT`, default `19001`), reads the root
credentials from `platform-secrets` (administration only) and the dedicated credentials from
`app-secrets`:

```bash
./scripts/storage/ensure-bucket.sh
```

### Hostinger: automatic on deploy

`scripts/deploy/hostinger-deploy.sh` runs the same idempotent provisioning after MinIO is ready
and before resuming the applications. In SSH mode it tunnels the MinIO service through the node
and uses `mc` on the runner; the deploy workflow installs the pinned `mc` binary. No manual
bucket creation is needed on a normal deploy.

To repair a cluster without deploying, point `KUBECONFIG` at the production cluster and run the
portable script:

```bash
KUBECONFIG=~/.kube/friendly-e-shop.yaml ./scripts/storage/ensure-bucket.sh
```

### Hostinger: manual `mc` alternative

If you prefer to reach MinIO outside the cluster, use the MinIO admin alias (replace
`<admin-user>` / `<admin-password>` with the root credentials from the rendered secret):

```bash
mc alias set minio https://minio.<base-domain> <admin-user> <admin-password>
mc mb --ignore-existing minio/shop-images
mc admin policy create minio shop-images-rw shop-images-rw.json   # the JSON above
mc admin user add minio <shop-images-access-key> <shop-images-secret-key>
mc admin policy attach minio shop-images-rw --user <shop-images-access-key>
```

## Dedicated credentials

The dedicated credentials live in `app-secrets` as `shop-images-access-key` and
`shop-images-secret-key`.

- **Minikube:** development-only values in
  `kubernetes/overlays/minikube/resources/secrets.yaml` (`account-images` /
  `account-images-local`). They are not production secrets and are never reused outside the local
  cluster.
- **Hostinger:** `kubernetes/overlays/hostinger/secrets.placeholder.yaml` ships the keys as
  `REPLACE_ME`. Replace them with the real dedicated credentials, then encrypt with SOPS before
  deploying (`AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh`) and swap the resource to
  `secrets.enc.yaml`. See [`secrets.md`](secrets.md) for the full flow.

Never commit the real credentials in clear text, and never reuse `minio-root-*` for the
application.

## Backup and restore

The backup and restore run automatically as part of the cluster lifecycle:

- `make destroy` backs up both buckets to their local folders **before** deleting the profile
  (best effort: only when the profile is running; it never blocks the destroy).
- `make deploy` uploads **missing** objects from the folders back into the buckets (no overwrite),
  so recreating the environment (`make destroy` → `make minikube-create` → `make deploy`) restores
  the shop images without touching newer ones.

You can also run them manually:

```bash
make backup-images   # mirror the buckets to their folders (overwrite)
make restore-images  # mirror the folders to the buckets (overwrite)
```

Each bucket uses its own folder: `shop-images` → `media/shop-images` and `product-images` →
`media/images`; objects are never mixed. Both commands open a temporary port-forward to
`service/minio` and use `mc mirror`. Override the folders and buckets with `SHOP_IMAGES_DIR` /
`SHOP_IMAGES_BUCKET` (and `PRODUCT_IMAGES_DIR` / `PRODUCT_IMAGES_BUCKET`). The scripts read the
root credentials from `platform-secrets` for administration only. `RESTORE_OVERWRITE=0` makes the
restore copy only missing objects (this is what `make deploy` uses); a folder that does not exist
is skipped with a warning.

## Environment wiring

- `account-api` (`kubernetes/base/account-api/deployment.yaml`):
  - `S3_ENDPOINT=http://minio.platform.svc.cluster.local:9000`
  - `S3_BUCKET=shop-images`
  - `S3_ACCESS_KEY` ← `secretKeyRef` `app-secrets/shop-images-access-key`
  - `S3_SECRET_KEY` ← `secretKeyRef` `app-secrets/shop-images-secret-key`

  Endpoint and bucket are not secrets and are delivered inline; the keys arrive by `secretKeyRef`,
  so no credential is literal in the manifests. The cluster DNS values are identical in Minikube
  and Hostinger; only the secret material changes per overlay.

## Network and private access

- The base `platform-ingress` NetworkPolicy already allows TCP `9000` from `apps` (and `platform`)
  to MinIO; no new port is opened and the policy is not modified.
- The bucket is private: no anonymous policy is configured. Verify with
  `mc anonymous get friendly/shop-images` (it should not report public access).

## Verification

- `kubectl -n platform exec minio-0 -- mc ls local/shop-images` (or `mc ls friendly/shop-images`
  after running the script) lists the bucket.
- `kubectl -n apps get deployment account-api -o jsonpath='{.spec.template.spec.containers[0].env}'`
  shows the four `S3_*` variables and that the two keys use `secretKeyRef`.
- `mc anonymous get friendly/shop-images` shows no public read access.
- With the dedicated credentials, writing/reading/deleting in `shop-images` works while access to
  `product-images` is denied.
- After `make backup-images`, the shop objects appear under `media/shop-images` and the product
  objects under `media/images`.
