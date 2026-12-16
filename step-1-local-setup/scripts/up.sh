#!/usr/bin/env bash
# One-shot: create the k3d cluster, install Argo CD, print login info.
set -euo pipefail
cd "$(dirname "$0")/.."

for bin in docker k3d kubectl; do
  command -v "$bin" >/dev/null || { echo "Missing: $bin (see README prerequisites)"; exit 1; }
done

if k3d cluster list -o json | grep -q '"name":"argocd-lab"'; then
  echo "Cluster argocd-lab already exists, reusing it."
  kubectl config use-context k3d-argocd-lab
else
  k3d cluster create --config k3d/cluster.yaml
fi

echo "Installing Argo CD..."
kubectl apply -k argocd/ --server-side --force-conflicts

echo "Waiting for Argo CD to be ready (can take 1-3 minutes)..."
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s
kubectl -n argocd rollout status deploy/argocd-repo-server --timeout=300s
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
# argocd-server reads server.insecure only at startup; restart once so the patch applies.
kubectl -n argocd rollout restart deploy/argocd-server
kubectl -n argocd rollout status deploy/argocd-server --timeout=300s

PASS=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)
cat <<MSG

Argo CD is up.
  UI:        http://argocd.localhost:8080
  User:      admin
  Password:  $PASS
  CLI login: argocd login argocd.localhost:8080 --username admin --password '$PASS' --plaintext --grpc-web

Next: kubectl apply -f apps/guestbook.yaml
MSG
