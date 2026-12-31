# Secrets

Minikube uses committed development-only values. They must never be reused outside the local cluster.

A real Google OAuth client can live as `client_secret_*.apps.googleusercontent.com.json` next to the application folders, outside any git repo. `make deploy` loads that file into the running `app-secrets` after applying the overlay, so the committed placeholders are not the values the pod keeps. Do not copy that JSON into `account-api` or `infra`.

Hostinger uses `secrets.placeholder.yaml` only so the template can be rendered and validated. Do not deploy those values. That includes `google-client-id` and `google-client-secret`: production values must never sit in cleartext in the versioned deploy source of truth.

The SMTP keys `smtp-username` and `smtp-password` in `app-secrets` follow the same flow: production values are Brevo SMTP credentials. See [`email-smtp.md`](email-smtp.md) for the manual Brevo procedure, DNS setup and restarting the `notifications-api` pods after applying the secret.

The WhatsApp key `whatsapp-access-token` in `app-secrets` also follows this flow: production values are WhatsApp Cloud API access tokens. See [`whatsapp-cloud-api.md`](whatsapp-cloud-api.md) for the Meta account and application setup, token handling, per-environment values, updating and re-encrypting the secret with SOPS, and restarting the `notifications-api` pods.

1. Generate an age key with `age-keygen -o ~/.config/sops/age/keys.txt`.
2. Put its public recipient in `.sops.yaml` (`creation_rules[].age`). The rule must match `kubernetes/overlays/hostinger/secrets\.(placeholder|enc)\.yaml$`; alternatively export `AGE_RECIPIENT`.
3. Replace every placeholder in `kubernetes/overlays/hostinger/secrets.placeholder.yaml` (Google OAuth, Grafana admin password, the `product-images-*` and `shop-images-*` MinIO credentials, the Brevo SMTP credentials `smtp-username`/`smtp-password`, the WhatsApp Cloud API token `whatsapp-access-token` and the two `ghcr-pull-secret` entries). The GHCR entries take a GitHub token with `read:packages`; `.dockerconfigjson` is a docker config for `ghcr.io` (`auth` is base64 of `username:token`). The `product-images-*` and `shop-images-*` keys are the dedicated per-bucket credentials used by catalog-api and account-api; see [`product-images.md`](product-images.md) and [`shop-images.md`](shop-images.md). The `whatsapp-access-token` key is the WhatsApp Cloud API access token used by `notifications-api`; see [`whatsapp-cloud-api.md`](whatsapp-cloud-api.md).
4. Run `AGE_RECIPIENT=age1... ./scripts/secrets/encrypt.sh`. It writes `kubernetes/overlays/hostinger/secrets.enc.yaml`.
5. Restore the placeholder to `REPLACE_ME` with `git checkout -- kubernetes/overlays/hostinger/secrets.placeholder.yaml`. Commit `.sops.yaml` and `secrets.enc.yaml`; never commit plaintext or the private age key. The encrypted file must include the `shop-images-access-key`/`shop-images-secret-key` keys so Hostinger delivers the shop credentials through the encrypted secret, the `smtp-username`/`smtp-password` keys so Hostinger delivers the Brevo SMTP credentials, and the `whatsapp-access-token` key so Hostinger delivers the WhatsApp Cloud API token; see [`email-smtp.md`](email-smtp.md) for the step-by-step SMTP update and [`whatsapp-cloud-api.md`](whatsapp-cloud-api.md) for the WhatsApp token update and `notifications-api` pod restart.
6. The Hostinger kustomization does not include `secrets.placeholder.yaml`. Apply the decrypted secrets before the overlay:

   ```bash
   export SOPS_AGE_KEY_FILE="$HOME/.config/sops/age/keys.txt"   # macOS: SOPS does not search ~/.config by default
   kubectl apply -f kubernetes/base/namespaces.yaml
   sops -d kubernetes/overlays/hostinger/secrets.enc.yaml | kubectl apply -f -
   ```

Grafana's admin password is `grafana-admin-password` in `observability-secrets`.

For the step-by-step procedure to update Hostinger secrets after the initial setup, see [`hostinger-secrets.md`](hostinger-secrets.md). For the Brevo SMTP credentials and the `notifications-api` restart, see [`email-smtp.md`](email-smtp.md). For the WhatsApp Cloud API setup, values, SOPS update and `notifications-api` restart, see [`whatsapp-cloud-api.md`](whatsapp-cloud-api.md).
