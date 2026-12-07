# Continuous deployment

Production is the single-node K3s cluster on Hostinger. `fes-infra` owns the
manifests, the image pins and the deploy; application repositories only build
and publish images. A merge to `main` in `fes-infra` is the only event that
deploys.

## Branch model

| Branch | Purpose |
|---|---|
| `dev` | Integration. Pull requests, CI, ad-hoc work. |
| `main` | Production. Every push deploys to Hostinger. |

All repositories currently have `main` as a strict ancestor of `dev`, so the
first promotion is a fast-forward:

```bash
for repo in fes-infra fes-account-api fes-analytics-api fes-catalog-api \
            fes-client-web fes-notifications-api fes-order-api fes-panel-api \
            fes-panel-web fes-payment-api; do
  git -C "$repo" fetch origin
  git -C "$repo" push origin origin/dev:main
done
```

After that, release `dev` to `main` with a pull request or a fast-forward. Do
not push directly to `main` unless it is an intentional release.

Protect `main` in every repository: require a pull request, require the CI
checks (`CI` in `fes-infra`, the application `CI`), and disallow direct pushes
except for the release bot. Every push to `fes-infra` `main` deploys, so a
direct push is a production release.

## Release flow

```mermaid
flowchart LR
  appPr[App PR merged to app main] --> publish[Publish image sha-commit]
  publish --> pinPr[Bot PR pin service to sha-commit in fes-infra]
  pinPr --> infraMain[fes-infra main]
  infraMain --> deploy[Deploy to Hostinger over SSH]
  deploy --> rollouts[Resume app batches and wait]
  rollouts --> smoke[Public smoke test]
  smoke -->|failure| undo[rollout undo]
```

1. An application pull request is merged to `main` in its repository.
2. `publish-image.yml` builds the image and pushes it as `sha-<full commit>`,
   `latest` and the release tag. Production only uses `sha-<full commit>`.
3. The same workflow calls the reusable
   `.github/workflows/update-image-pin.yml` in `fes-infra`. It opens or updates
   the `pin/<service>` pull request against `fes-infra` `main`.
4. Merging that pull request runs `Deploy to Hostinger`.
5. The deploy applies the overlay with every application Deployment paused,
   waits for platform, observability and topology jobs, then resumes the
   applications in the batches from `scripts/deploy/hostinger-batches.conf`,
   waiting for each rollout. The Hostinger overlay sets `maxSurge: 1` and
   `maxUnavailable: 0`, so the old pod keeps serving until the new one is
   Ready. Applications are never scaled to zero.
6. A failed rollout or smoke test triggers `kubectl rollout undo` for the
   deployments resumed in that run and fails the job.

## One-time setup

### 1. SSH deploy user on the node

Run on the VPS as root:

```bash
adduser --disabled-password --gecos "" deploy
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
install -d -m 700 -o deploy -g deploy /home/deploy/.kube
install -m 600 -o deploy -g deploy /etc/rancher/k3s/k3s.yaml /home/deploy/.kube/config
```

The K3s kubeconfig already points at `https://127.0.0.1:6443`, which is valid
from the node itself. The K3s `kubectl` symlink defaults to
`/etc/rancher/k3s/k3s.yaml`, which only root can read, so the deploy user must
point `KUBECONFIG` at its own copy:

```bash
sudo -u deploy env HOME=/home/deploy KUBECONFIG=/home/deploy/.kube/config kubectl get nodes
```

Generate the key pair on the machine that runs the release (your laptop) and
paste the public key into the deploy user's `authorized_keys` as root. Do not
use `ssh-copy-id`: `deploy` has no password, so there is nothing to
authenticate with.

On your laptop:

```bash
ssh-keygen -t ed25519 -C "github-actions-hostinger-deploy" -f ~/.ssh/hostinger_deploy -N ""
cat ~/.ssh/hostinger_deploy.pub   # copy this line
ssh-keyscan <vps-ip>              # store this output as HOSTINGER_SSH_KNOWN_HOSTS
```

On the VPS as root:

```bash
nano /home/deploy/.ssh/authorized_keys   # paste the public key; no AAAA placeholders
chown deploy:deploy /home/deploy/.ssh/authorized_keys
chmod 600 /home/deploy/.ssh/authorized_keys
```

From your laptop:

```bash
ssh -i ~/.ssh/hostinger_deploy deploy@<vps-ip> 'KUBECONFIG=/home/deploy/.kube/config kubectl get nodes'
```

This user has the same cluster permissions as the K3s admin kubeconfig because
it deploys every namespace and applies Secrets. Restrict the key to the CI
only.

### 2. GitHub secrets

In `Dariosoft/fes-infra` (repository secrets, or organization secrets shared
with it):

| Secret | Value |
|---|---|
| `HOSTINGER_SSH_HOST` | VPS IPv4 or hostname |
| `HOSTINGER_SSH_USER` | `deploy` |
| `HOSTINGER_SSH_KEY` | private key of the CI key pair |
| `HOSTINGER_SSH_PORT` | SSH port; empty uses 22 |
| `HOSTINGER_SSH_KNOWN_HOSTS` | output of `ssh-keyscan <vps-ip>` |
| `SOPS_AGE_KEY` | content of the private age key (`prod/sops/keys.txt`) |

`SOPS_AGE_KEY` must decrypt
`kubernetes/overlays/hostinger/secrets.enc.yaml`. The runner writes it to a
temporary file, decrypts the Secrets and streams them to `kubectl apply -f -`
over SSH. No plaintext file is written to the node.

The `production` environment can require reviewers under
**Settings -> Environments -> production**. Without reviewers, every push to
`main` deploys immediately.

### 3. Image pin token

Create a fine-grained personal access token with access to
`Dariosoft/fes-infra` only:

- Contents: read and write
- Pull requests: read and write
- Metadata: read

Store it as the organization secret `IMAGE_PIN_TOKEN`, shared with the nine
application repositories. Their `publish-image.yml` passes it to the reusable
workflow. The `GITHUB_TOKEN` of an application repository cannot write to
`fes-infra`.

## Application workflow change

Every application `publish-image.yml` must publish the full commit tag and call
the pin workflow. Add `sha-${GITHUB_SHA}` to the tags and this job:

```yaml
  pin:
    name: Propose production image pin
    needs: publish
    if: github.ref == 'refs/heads/main'
    uses: Dariosoft/fes-infra/.github/workflows/update-image-pin.yml@main
    with:
      service: catalog-api
      tag: sha-${{ github.sha }}
      source_repository: ${{ github.repository }}
      source_sha: ${{ github.sha }}
    secrets:
      IMAGE_PIN_TOKEN: ${{ secrets.IMAGE_PIN_TOKEN }}
```

`service` must match the directory name in `kubernetes/base/`. The pin workflow
targets `fes-infra` `main`, so it must exist there. The pull request can be
merged manually or with auto-merge.

Pin pull requests target `main` directly because they are production releases.
Do not edit the `images:` block of `kubernetes/overlays/hostinger/kustomization.yaml`
on `dev` by hand: when `dev` is promoted, Git keeps the image lines changed on
`main`. Merge `main` back into `dev` after a release if you want `dev` to show
the deployed tags.

## Manual operations

```bash
# Render and validate the batch plan without touching the cluster.
./scripts/deploy/hostinger-deploy.sh --validate-only

# Deploy locally with a kubeconfig that points at Hostinger.
KUBECONFIG=~/projects/friendly-e-shop/prod/k3s/friendly-e-shop.yaml \
  SECRETS_FILE=kubernetes/overlays/hostinger/secrets.enc.yaml \
  make deploy-hostinger

# Deploy from a machine that only has SSH access.
DEPLOY_SSH_HOST=<vps-ip> DEPLOY_SSH_USER=deploy \
  SECRETS_FILE=kubernetes/overlays/hostinger/secrets.enc.yaml \
  make deploy-hostinger

# Pin one service by hand.
make pin-image SERVICE=catalog-api TAG=sha-<full-commit>
```

## Rollback

The deploy already undoes the deployments it resumed when a rollout or the
smoke test fails. To roll back by hand:

```bash
kubectl -n apps rollout undo deployment/catalog-api
kubectl -n apps rollout status deployment/catalog-api --timeout=600s
```

For an auditable rollback, pin the previous `sha-<commit>` in a pull request
and merge it to `main`; the same sequential deploy runs again.

## Notes

- The Hostinger overlay stays on PodSecurity `baseline`; the deploy does not
  copy the Minikube `privileged` namespace or `hostPath` mounts.
- The application Deployments use `maxSurge: 1` and `maxUnavailable: 0`, so a
  rollout briefly runs the old and the new pod together. Database migrations
  run on startup and must be backward-compatible for at least one release
  (expand/contract), because both versions coexist during the rollout.
- `imagePullPolicy` stays `IfNotPresent`: the tags are immutable per commit, so
  the node pulls a new image only when the tag changes.
- `latest` is published for convenience but never deployed; the policy rejects
  it in rendered manifests.
- Platform and observability workloads are not paused. Only `apps`
  Deployments are serialized.
- The topology Jobs are kept after completion so the application
  `initContainers` can observe them. If a broker volume is lost, delete the Job
  and rerun the deploy.
