#!/usr/bin/env bash
# Encrypt the storefront API token for one environment and add it to that
# environment's overlay. The output file is safe to commit: only the Sealed
# Secrets controller in YOUR cluster can decrypt it.
# Usage: ./scripts/seal-secret.sh dev|staging|prod
set -euo pipefail
ENV="${1:?usage: $0 dev|staging|prod}"
DIR="$(cd "$(dirname "$0")/.." && pwd)"
OVERLAY="$DIR/apps/storefront/overlays/$ENV"
[[ -d "$OVERLAY" ]] || { echo "no overlay for '$ENV'"; exit 1; }

# Read the value without echoing it or leaving it in shell history.
read -rsp "API_TOKEN for $ENV: " TOKEN; echo

kubectl create secret generic storefront-secrets \
  --namespace "storefront-$ENV" \
  --from-literal=API_TOKEN="$TOKEN" \
  --dry-run=client -o yaml |
kubeseal --format yaml \
  --controller-name sealed-secrets-controller \
  --controller-namespace kube-system \
  > "$OVERLAY/sealed-secret.yaml"

# Switch the resource on in kustomization.yaml (idempotent).
sed -i.bak 's|^  # - sealed-secret.yaml.*|  - sealed-secret.yaml|' "$OVERLAY/kustomization.yaml" && rm -f "$OVERLAY/kustomization.yaml.bak"

echo "Wrote $OVERLAY/sealed-secret.yaml. Next:"
echo "  git add $OVERLAY && git commit -m 'storefront $ENV: add sealed API token' && git push"
