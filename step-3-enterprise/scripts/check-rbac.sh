#!/usr/bin/env bash
# Test the RBAC policy in config/argocd-rbac-cm.yaml BEFORE applying it.
# Reads the local file only (the argocd CLI still wants a working kubeconfig).
# Each line: expected  subject  action  resource  object
set -uo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
POLICY="$DIR/config/argocd-rbac-cm.yaml"
fail=0
while read -r expected subject action resource object; do
  [[ -z "$expected" || "$expected" == \#* ]] && continue
  if argocd admin settings rbac can "$subject" "$action" "$resource" "$object" \
       --policy-file "$POLICY" --quiet; then got=yes; else got=no; fi
  if [[ "$got" == "$expected" ]]; then mark="ok  "; else mark="FAIL"; fail=1; fi
  printf '%s %-32s %-8s %-15s %-35s -> %s\n' "$mark" "$subject" "$action" "$resource" "$object" "$got"
done <<'CASES'
# expected subject                          action   resource         object
yes alice                                   get      applications     team-storefront/storefront-prod
yes alice                                   sync     applications     team-storefront/storefront-dev
yes alice                                   sync     applications     team-storefront/storefront-staging
no  alice                                   sync     applications     team-storefront/storefront-prod
no  alice                                   delete   applications     team-storefront/storefront-dev
no  alice                                   get      applications     default/podinfo-dev
yes bob                                     get      applications     team-storefront/storefront-dev
no  bob                                     sync     applications     team-storefront/storefront-dev
yes my-github-org:storefront-leads          sync     applications     team-storefront/storefront-prod
yes my-github-org:platform-team             delete   applications     platform/root
yes bob                                     get      logs             team-storefront/storefront-dev
no  someone-else                            get      applications     team-storefront/storefront-dev
CASES
exit $fail
