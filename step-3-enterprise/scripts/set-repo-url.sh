#!/usr/bin/env bash
# Point every repoURL in this step at your own Git repo (the Sealed Secrets
# Helm repo is left alone).
# Usage: ./scripts/set-repo-url.sh https://github.com/<you>/<repo>.git
set -euo pipefail
NEW_URL="${1:?usage: $0 <git-repo-url>}"
OLD_URL="https://github.com/fodiye/learn-git-ops-fodiye.git"
DIR="$(cd "$(dirname "$0")/.." && pwd)"
grep -rl "$OLD_URL" "$DIR/bootstrap" "$DIR/argocd" | while read -r f; do
  sed -i.bak "s#${OLD_URL}#${NEW_URL}#g" "$f" && rm -f "$f.bak"
done
grep -rn "github.com" "$DIR/bootstrap" "$DIR/argocd"
