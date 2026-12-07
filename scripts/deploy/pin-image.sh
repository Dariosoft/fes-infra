#!/usr/bin/env bash
# Pins one Hostinger application image to an immutable commit tag.
#
# Usage: ./scripts/deploy/pin-image.sh <service> <sha-commit>
#
# The immutable tag is what the publish-image workflow pushes on every merge to
# main (sha-<full commit>). The script edits only the applications' images
# entry in kubernetes/overlays/hostinger/kustomization.yaml and leaves the rest
# of the file formatting untouched.

. "$(dirname "$0")/../lib/common.sh"

SERVICE=${1:-}
TAG=${2:-}

if [[ -z "$SERVICE" || -z "$TAG" ]]; then
  log_error "Usage: $0 <service> <sha-commit>"
  exit 1
fi

case "$SERVICE" in
  account-api|catalog-api|order-api|payment-api|analytics-api|notifications-api|client-web|panel-api|panel-web) ;;
  *)
    log_error "Unknown service: $SERVICE"
    exit 1
    ;;
esac

if [[ ! "$TAG" =~ ^sha-[0-9a-f]{7,40}$ ]]; then
  log_error "The production tag must be immutable: sha-<7 to 40 hex characters>. Got: $TAG"
  exit 1
fi

require_cmd python3

FILE="$INFRA_ROOT/kubernetes/overlays/hostinger/kustomization.yaml"

python3 - "$FILE" "$SERVICE" "$TAG" <<'PY'
import re
import sys

path, service, tag = sys.argv[1:4]
with open(path, encoding="utf-8") as handle:
    text = handle.read()

pattern = re.compile(
    r"(\{name: friendly-e-shop/%s,[^\n]*?newTag: )[^,}\n]+" % re.escape(service)
)
matches = pattern.findall(text)
if len(matches) != 1:
    sys.exit(
        f"Expected exactly one image entry for {service} in {path}, found {len(matches)}"
    )

updated = pattern.sub(lambda match: match.group(1) + tag, text)
if updated == text:
    print(f"{service} is already pinned to {tag}")
else:
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(updated)
    print(f"Pinned {service} to {tag}")
PY

git -C "$INFRA_ROOT" --no-pager diff -- kubernetes/overlays/hostinger/kustomization.yaml || true
