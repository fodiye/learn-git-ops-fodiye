#!/usr/bin/env bash
# Delete the lab cluster and everything in it.
set -euo pipefail
k3d cluster delete argocd-lab
