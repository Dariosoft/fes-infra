# Friendly E-Shop Infrastructure

Portable Kubernetes infrastructure for local Minikube development and a future single-node K3s deployment on Hostinger.

## Local Quick Start

Start Docker Desktop, then run:

```bash
make bootstrap
make doctor
make minikube-create
make deploy
make smoke-test
```

The Minikube profile uses 6 CPUs and 8 GiB RAM by default. Override them with `MINIKUBE_CPUS` and `MINIKUBE_MEMORY`.

`make deploy` and `make start` start the applications in batches defined in
`scripts/deploy/app-start-batches.conf`; each batch must become Ready before the next one
starts, so the single node does not compile several Java services or run several dev
servers at once. In Minikube, the application Deployments use `strategy: Recreate` and
more tolerant startup/liveness/readiness probes to avoid overlapping pods and restarts
during live-reload builds.

Java live images are built with the Maven Central mirror in
`scripts/build/maven-settings.xml` because Maven Central rate-limits repeated image builds
(HTTP 429). `deploy.sh` verifies every app image in containerd after building it and stops
with an error if one is missing, so a failed `minikube image build` cannot leave pods in
`ErrImageNeverPull`.

If the live-reload pods log `EBADF` or `Bad file descriptor`, the Minikube 9p source
mount is broken. Run `make remount`: it checks the mount with a deep `stat`/`find`
probe, restarts the userspace mount when needed, and then restarts the applications in
batches. Hostinger uses prebuilt images without the 9p mount, so this failure mode does
not apply there.

Local endpoints:

| Endpoint | URL |
|---|---|
| Storefront | https://market.friendly-e-shop.duckdns.org |
| Seller panel | https://panel.friendly-e-shop.duckdns.org |
| API | https://api.friendly-e-shop.duckdns.org |
| Grafana | http://grafana.friendly-e-shop.test |
| Mailpit | http://mailpit.friendly-e-shop.test |

On macOS with Docker Desktop, run `make tunnel`: it maps `market.friendly-e-shop.duckdns.org`, `panel.friendly-e-shop.duckdns.org`, `api.friendly-e-shop.duckdns.org`, `grafana.friendly-e-shop.test` and `mailpit.friendly-e-shop.test` to `127.0.0.1` in `/etc/hosts` and forwards the local Ingress. `make smoke-test` uses a temporary port-forward and does not require either step. Grafana development credentials are `admin` / `grafana-local`. The DuckDNS certificate installed by `make deploy` is local; the browser will ask before trusting HTTPS.

## Debugging catalog-api

After applying the Minikube overlay with `make deploy`, choose a Java API attach profile in VS Code and press F5. The IDE opens a temporary port-forward to the selected running pod and closes it when the debug session ends. Available profiles are `catalog-api` (5005), `account-api` (5006), `order-api` (5007) and `payment-api` (5008). Minikube enables JDWP only for these local deployments; the Hostinger overlay does not enable the debugger. Requests through the local API Ingress are handled by the same pods attached to VS Code.

RabbitMQ and MinIO management interfaces remain internal. Access them with port forwarding:

```bash
kubectl -n platform port-forward service/rabbitmq 15672:15672
kubectl -n platform port-forward service/minio 9001:9001
```

## Seed demo catalog

With the applications running, create N published demo products distributed evenly across
all existing accounts:

```bash
make seed-products COUNT=200
```

The command reads account IDs from the `accounts` database, creates each product through
`catalog-api`, publishes it, and generates a tiny representative SVG image for its category.
It uses a temporary port-forward to `catalog-api`; override `SEED_CATALOG_PORT` when that port
is busy. Product names include a `SEED_RUN_ID` timestamp so repeated runs do not duplicate names;
set a readable label with `SEED_RUN_ID=lanzamiento`, or `SEED_PREFIX=""` to omit `Demo`.

## Use production

See `docs/architecture.md`, `docs/stack.md`, `docs/secrets.md`, `docs/backups.md`, `docs/hostinger.md`, `docs/validation.md`, `docs/ci-cd.md` and `docs/IMPLEMENTATION_PLAN.md` before changing the production-oriented template.

## Continuous deployment

Every push to `main` deploys to the Hostinger K3s node through
`.github/workflows/deploy-hostinger.yml`. Application repositories publish an
immutable `sha-<commit>` image and open a pull request that pins it in
`kubernetes/overlays/hostinger/kustomization.yaml`; merging that pull request
is the release. The deploy pauses the application Deployments, applies the
overlay, and resumes them in batches without scaling to zero. See
`docs/ci-cd.md` for the branch model, secrets and SSH setup.
