#!/usr/bin/env bash
# Port-forward one of the step 2 apps and print the URL.
# Usage: ./scripts/open-app.sh plain|helm|dev|prod
set -euo pipefail
case "${1:-}" in
  plain) NS=gitops-plain; PORT=8081 ;;
  helm)  NS=gitops-helm;  PORT=8082 ;;
  dev)   NS=gitops-dev;   PORT=8083 ;;
  prod)  NS=gitops-prod;  PORT=8084 ;;
  *) echo "usage: $0 plain|helm|dev|prod"; exit 1 ;;
esac
echo "Open http://localhost:${PORT}  (Ctrl+C to stop)"
kubectl -n "$NS" port-forward svc/podinfo "${PORT}:80"
