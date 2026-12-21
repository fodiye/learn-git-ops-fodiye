# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A step-by-step Argo CD learning repo (GitOps), mostly Kubernetes YAML. Every Argo CD Application points back at this repo (`https://github.com/fodiye/learn-git-ops-fodiye.git`, branch `main`), so a change only takes effect on the cluster once it is pushed to `main`. Each `step-N-*/` folder has its own `README.md` (guide) and, for steps 2–3, `EXERCISES.md`; step 4 also has `RUNBOOK.md`. Read the step README before changing a step.

The owner is using it to learn GitOps. When making changes, explain the GitOps concept behind them (sync, drift, self-heal, promotion and so on). Keep the files simple and well commented, in the same style as the existing ones, and don't add production-grade complexity the step guides don't cover.

Argo CD is pinned in one place: `step-1-local-setup/argocd/kustomization.yaml` (v3.6.7). Change that line to upgrade.

## Task notes

Every finished task must leave a note artifact: a short Markdown file at `notes/YYYY-MM-DD-<task-slug>.md`. It covers what was asked, what changed (files touched), the GitOps concept involved, how it was verified (or that it wasn't), and any follow-ups. Write the note before reporting the task as done.

## Commands

- Cluster up/down (k3d cluster `argocd-lab`, installs Argo CD, UI at `http://argocd.localhost:8080`): `step-1-local-setup/scripts/up.sh` / `down.sh`
- Re-point Applications at another fork: `step-2-gitops-app/scripts/set-repo-url.sh <git-url>` and `step-3-enterprise/scripts/set-repo-url.sh <git-url>`. Step 4 Applications and `step-3-enterprise/bootstrap/root-app.yaml` hard-code `repoURL`, so check those too.
- Validate manifests before pushing (there is no test suite for the YAML): `kubectl kustomize <overlay-dir>` or `helm template step-2-gitops-app/helm/podinfo-app -f <values-file>`
- Step 3 helpers: `scripts/check-rbac.sh`, `scripts/seal-secret.sh`, `scripts/configure-sso.sh`
- Step 4 demo app (Python, in `step-4-production/app/`): `pip install -r requirements-dev.txt && python -m pytest -q`; single test: `python -m pytest -q tests/test_app.py::<test_name>`

## Architecture

- **Step 2**: one app (podinfo) deployed three ways: `manifests/plain`, `helm/podinfo-app` (`values-dev|prod.yaml`) and `kustomize/{base,overlays/dev|prod}`. The Applications in `argocd-apps/` select which one is synced.
- **Step 3 (App of Apps + ApplicationSet)**: `bootstrap/root-app.yaml` is the only Application applied by hand. It recursively syncs `step-3-enterprise/argocd/` (AppProjects, platform namespaces/quotas/sealed-secrets, and `appsets/storefront.yaml`). The ApplicationSet uses a git *files* generator over `apps/storefront/overlays/<env>/env.yaml`, so adding an overlay folder with an `env.yaml` (plus a namespace in `argocd/platform/`) creates a new environment. Argo CD's own config (RBAC, SSO, local users) lives in `config/` and is applied manually. `examples/` is reference only and is not synced.
- **Step 4 (delivery pipeline)**: `app/` is built by `.github/workflows/step4-demo-app-ci.yaml`. A push to `main` runs tests, builds and pushes a multi-arch image to GHCR, runs a Trivy scan, then commits the new tag into `deploy/overlays/dev`. A `vX.Y.Z` tag builds a release image, which Argo CD Image Updater (`argocd/image-updater/`) picks up for staging. `step4-promote-prod.yaml` is a manual workflow that copies the staging tag into `deploy/overlays/prod` through a PR, and merging that PR is the prod approval. Notifications and monitoring (kube-prometheus-stack) live under `step-4-production/argocd/`, and the `argocd/apps/` Applications are tied together with a kustomization.

## Gotchas

- GitHub only reads workflows from the repo root `.github/workflows/`, so the step 4 workflows live there, not in the step folder.
- The CI "bump dev" commit is a bot commit with `[skip ci]`. Pull before pushing changes to `deploy/overlays/*`, because the bot edits those files' image tags.
- `*.example.yaml` secret files are templates. Never commit real credentials. Use `seal-secret.sh` (Sealed Secrets) for anything that has to be in Git.
