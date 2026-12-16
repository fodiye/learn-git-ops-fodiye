#!/usr/bin/env bash
# Turn on GitHub login for Argo CD (Dex).
# 1. Create a GitHub OAuth App: GitHub > Settings > Developer settings > OAuth Apps
#      Homepage URL:  http://argocd.localhost:8080
#      Callback URL:  http://argocd.localhost:8080/api/dex/callback
# 2. export GITHUB_CLIENT_ID=...  GITHUB_CLIENT_SECRET=...
# 3. ./scripts/configure-sso.sh
set -euo pipefail
: "${GITHUB_CLIENT_ID:?export GITHUB_CLIENT_ID first}"
: "${GITHUB_CLIENT_SECRET:?export GITHUB_CLIENT_SECRET first}"
DIR="$(cd "$(dirname "$0")/.." && pwd)"

# The secret goes into the argocd-secret Secret, never into Git.
kubectl -n argocd patch secret argocd-secret --type merge \
  -p "{\"stringData\":{\"dex.github.clientSecret\":\"${GITHUB_CLIENT_SECRET}\"}}"

# The client ID is not secret; fill it into a temp copy of the patch and apply it.
TMP="$(mktemp)"; trap 'rm -f "$TMP"' EXIT
sed "s#GITHUB_CLIENT_ID_PLACEHOLDER#${GITHUB_CLIENT_ID}#" "$DIR/config/argocd-cm-sso-github.yaml" > "$TMP"
kubectl -n argocd patch configmap argocd-cm --type merge --patch-file "$TMP"

# Dex and the API server read this config at start-up.
kubectl -n argocd rollout restart deployment argocd-dex-server argocd-server
kubectl -n argocd rollout status deployment argocd-server --timeout=120s
echo "Done. Open http://argocd.localhost:8080 and click 'LOG IN VIA GITHUB'."
