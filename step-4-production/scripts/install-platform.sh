#!/usr/bin/env bash
# Installs the step 4 platform pieces on the k3d cluster from step 1, in order.
# Safe to re-run. Run from the repo root:  ./step-4-production/scripts/install-platform.sh
set -euo pipefail

IMAGE_UPDATER_VERSION="${IMAGE_UPDATER_VERSION:-v1.5.1}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"

echo "==> Context: $(kubectl config current-context)"
kubectl get ns argocd >/dev/null || { echo "Argo CD not found. Do step 1 first."; exit 1; }

echo "==> 1/5 Notification receiver + Argo CD notifications config"
kubectl apply -f "$HERE/argocd/notifications/receiver.yaml"
kubectl apply -f "$HERE/argocd/notifications/argocd-notifications-cm.yaml"

echo "==> 2/5 Monitoring stack (Argo CD installs kube-prometheus-stack)"
kubectl apply -f "$HERE/argocd/monitoring/kube-prometheus-stack.yaml"
echo "    waiting for the Prometheus Operator CRDs..."
until kubectl get crd servicemonitors.monitoring.coreos.com prometheusrules.monitoring.coreos.com >/dev/null 2>&1; do sleep 5; done
kubectl wait --for=condition=Established crd/servicemonitors.monitoring.coreos.com crd/prometheusrules.monitoring.coreos.com --timeout=180s
kubectl apply -f "$HERE/argocd/monitoring/monitoring-extras-app.yaml"

echo "==> 3/5 Argo CD Image Updater $IMAGE_UPDATER_VERSION"
kubectl apply -n argocd -f "https://raw.githubusercontent.com/argoproj-labs/argocd-image-updater/${IMAGE_UPDATER_VERSION}/config/install.yaml"
kubectl -n argocd rollout status deploy/argocd-image-updater-controller --timeout=180s

echo "==> 4/5 Git credentials for Image Updater write-back"
if ! kubectl -n argocd get secret image-updater-git-creds >/dev/null 2>&1; then
  if [[ -n "${GITHUB_PAT:-}" ]]; then
    kubectl -n argocd create secret generic image-updater-git-creds \
      --from-literal=username="${GITHUB_USER:-fodiye}" --from-literal=password="$GITHUB_PAT"
  else
    echo "    SKIPPED: set GITHUB_PAT (fine-grained, this repo, Contents read/write) and re-run,"
    echo "    or create the secret by hand (argocd/image-updater/git-creds.example.yaml)."
  fi
fi
kubectl apply -f "$HERE/argocd/image-updater/imageupdater-staging.yaml"

echo "==> 5/5 Demo app in dev, staging, prod"
kubectl apply -k "$HERE/argocd/apps"

cat <<MSG

Done. Next:
  argocd app list -l lab-step=4
  Grafana:      http://grafana.localhost:8080   (admin / admin)
  Demo apps:    http://demo-dev.localhost:8080  demo-staging  demo-prod
  Notifications: kubectl -n argocd-lab-tools logs -f deploy/notification-receiver
  Image Updater: kubectl -n argocd logs -f deploy/argocd-image-updater-controller
MSG
