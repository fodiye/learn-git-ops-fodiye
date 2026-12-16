#!/usr/bin/env bash
# Point every Argo CD Application in this step at your own Git repo.
# Usage: ./scripts/set-repo-url.sh https://github.com/<you>/<repo>.git
set -euo pipefail
NEW_URL="${1:?usage: $0 <git-repo-url>}"
DIR="$(cd "$(dirname "$0")/.." && pwd)"
for f in "$DIR"/argocd-apps/*.yaml; do
  sed -i.bak -E "s#^(\s*repoURL:).*#\1 ${NEW_URL}#" "$f" && rm -f "$f.bak"
done
grep -H "repoURL" "$DIR"/argocd-apps/*.yaml
