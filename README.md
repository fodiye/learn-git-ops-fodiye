# Argo CD learning repo

A hands-on path from "Argo CD on my laptop" to patterns you can use at work. Each step has a guide (`README.md`), hands-on exercises and ready-to-run files. All Argo CD Applications point at this repo, so push your changes here and watch them deploy.

| Step | Folder | What you learn | Level |
|---|---|---|---|
| 1 | [`step-1-local-setup/`](step-1-local-setup/) | k3d cluster, install Argo CD, UI and CLI, first sample app | Beginner |
| 2 | [`step-2-gitops-app/`](step-2-gitops-app/) | Your own app via GitOps: plain YAML, Helm, Kustomize; auto-sync, self-heal, prune, drift, rollback | Beginner → Intermediate |
| 3 | [`step-3-enterprise/`](step-3-enterprise/) | App of Apps, ApplicationSets, dev/staging/prod, Projects and RBAC, secrets, SSO | **Advanced (bigger step)** |
| 4 | [`step-4-production/`](step-4-production/) | CI image builds + Image Updater, notifications, monitoring, runbook | **Advanced (bigger step)** |

Each step folder is written by its own thread; folders without a link are still in progress.

## Tools you need

- Docker, `k3d`, `kubectl`, `argocd` CLI (step 1)
- `helm` (step 2 onward)
- `git` and a GitHub account

## Versions used

- Argo CD v3.6.7 (pinned in `step-1-local-setup/argocd/kustomization.yaml`; change that one line to upgrade)
- k3d v5.9 with its default k3s (v1.35)
