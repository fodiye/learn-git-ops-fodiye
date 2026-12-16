# Step 4: Production readiness

**Level: Advanced (bigger step).** Plan 3 to 4 hours, spread over two sessions if you like.

In steps 1 to 3 you pushed YAML and watched Argo CD sync it. Real teams also need to answer four questions:

1. **How does a new image get from a commit to a cluster?** (CI + Image Updater)
2. **How do I hear about a failed or broken deploy?** (Notifications)
3. **How do I see that Argo CD and the apps are healthy?** (Monitoring and alerts)
4. **What do I do at 3 AM when it breaks?** ([RUNBOOK.md](RUNBOOK.md))

This step builds all four around a small demo app deployed to three environments.

## The delivery flow you will build

```
 git push (app code)          git tag v1.2.0                 "Promote to prod" button
        |                           |                                 |
        v                           v                                 v
  GitHub Actions             GitHub Actions                    GitHub Actions
  test, build, scan          build 1.2.0                       opens a PR: prod -> staging's tag
  push sha-abc1234           push 1.2.0                               |
  commit tag -> dev overlay         |                          you review + merge
        |                           v                                 |
        |                Argo CD Image Updater                        |
        |                sees 1.2.0 > 1.1.0, commits                  |
        |                tag -> staging overlay                       |
        v                           v                                 v
   Argo CD syncs demo-dev     Argo CD syncs demo-staging       Argo CD syncs demo-prod
        \___________________________|_________________________________/
                                    v
           Notifications (webhook / Slack)  +  Prometheus alerts  +  Grafana
```

Every change to what runs in a cluster is a Git commit, so `git log` is your deploy history and `git revert` is your rollback. That is the main idea of this step.

The three environments use the two common ways to move image tags, so you can compare them:

| Env | Who changes the tag | Tags it follows | When to use this pattern at work |
|---|---|---|---|
| dev | CI commits to Git | every commit (`sha-xxxxxxx`) | You own the CI and want the bump in the same pipeline |
| staging | Argo CD Image Updater commits to Git | newest `1.x.y` release | Images come from another team or pipeline; you don't want CI to need write access to the config repo |
| prod | A pull request you merge | whatever was tested in staging | Anything that needs a human approval and an audit trail |

> Don't point CI *and* Image Updater at the same overlay: they would fight over the tag.

## What's in this folder

| Path | What it is |
|---|---|
| `app/` | Demo service (Python/Flask): `/`, `/healthz`, `/readyz`, `/metrics`. `FAIL_RATE` env var makes it return errors on purpose. |
| `deploy/base/` | Deployment (non-root, probes, limits, zero-downtime rollout), Service, PDB, Ingress, ServiceMonitor |
| `deploy/overlays/{dev,staging,prod}/` | Namespace, replicas, host name and **image tag** per environment |
| `../.github/workflows/step4-demo-app-ci.yaml` | CI: test, build multi-arch image, Trivy scan, push to GHCR, bump dev |
| `../.github/workflows/step4-promote-prod.yaml` | Manual workflow: opens a PR promoting staging's tag to prod |
| `argocd/apps/` | The three Argo CD Applications (auto-sync, self-heal, prune, retry, notification subscriptions) |
| `argocd/image-updater/` | `ImageUpdater` resource for staging, plus examples for the Git and registry secrets |
| `argocd/notifications/` | Notification services, triggers and templates, and a tiny in-cluster webhook receiver |
| `argocd/monitoring/` | kube-prometheus-stack installed by Argo CD, ServiceMonitors for Argo CD, alert rules |
| `scripts/install-platform.sh` | Installs everything above in the right order |
| `scripts/drill.sh` | Breaks things on purpose so you can practice the runbook |
| `RUNBOOK.md` | Reusable on-call runbook for Argo CD apps |

Versions used (checked December 2026): Argo CD 3.6.7, Argo CD Image Updater v1.5.1, kube-prometheus-stack 96.3.0.

## Before you start

- The k3d cluster and Argo CD from step 1 are running (`kubectl config current-context` shows `k3d-argocd-lab`), and the UI opens at http://argocd.localhost:8080.
- Argo CD can read the private repo `fodiye/learn-git-ops-fodiye` (you added repo credentials in step 2).
- Tools: `kubectl`, `argocd`, `git`, and **`yq` v4 by Mike Farah** (`brew install yq`; the Python `yq` package uses different syntax).
- Your k3d nodes need about 4 GB of free memory for the monitoring stack.

---

## Part A: CI builds the image and bumps dev (45 min)

### A1. Push the code and let CI run

The workflow lives at the repo root because GitHub only reads `.github/workflows/` there. It only runs when files under `step-4-production/app/` change.

```bash
git add .github/workflows/step4-*.yaml step-4-production
git commit -m "Step 4: production readiness"
git push
git tag v1.0.0 && git push origin v1.0.0     # the first release, used by all overlays
```

Open **Actions** in GitHub. You should see two runs of `step4-demo-app-ci`:

- the `main` push: test → build `sha-xxxxxxx` → Trivy scan → **bump-dev** commits `deploy(dev): demo-app sha-xxxxxxx [skip ci]`
- the `v1.0.0` tag: test → build `1.0.0`, `1.0`, `1` (no bump: tags go to staging through Image Updater)

`git pull` to get the bot's commit and look at `deploy/overlays/dev/kustomization.yaml`.

### A2. Make the image pullable from k3d

Packages pushed from a private repo are private. For the lab, the simplest fix is to make the package public: GitHub → your profile → **Packages** → `argocd-demo-app` → **Package settings** → **Change visibility** → Public. (The code stays private; only the image is public.)

At work you would keep it private and add an `imagePullSecret` to the Deployment, plus `pullSecret` in the `ImageUpdater` (see `argocd/image-updater/ghcr-pull-secret.example.yaml`).

### A3. Settings to check in the repo

- **Settings → Actions → General → Workflow permissions**: "Read and write permissions", and tick **"Allow GitHub Actions to create and approve pull requests"** (needed in Part B4).
- Optional but realistic: **Settings → Branches → add a rule for `main`** requiring a PR. If you do, the bot can't push to dev directly; switch `bump-dev` to opening a PR like the promote workflow does. That's exactly the trade-off teams discuss.

**Why no loop?** Pushes made with the built-in `GITHUB_TOKEN` never start new workflow runs, and the commit only touches `deploy/`, which the `paths` filter ignores anyway. `[skip ci]` is a third safety net.

## Part B: Install the platform and deploy three environments (45 min)

### B1. Create a token for Image Updater

Image Updater commits to Git, so it needs write access. Create a **fine-grained personal access token**: GitHub → Settings → Developer settings → Fine-grained tokens → only repository `learn-git-ops-fodiye` → **Contents: Read and write**. Expiry 30 days is fine for the lab.

### B2. Run the installer

```bash
export GITHUB_PAT=github_pat_xxx     # from B1; only used to create a Kubernetes Secret
./step-4-production/scripts/install-platform.sh
unset GITHUB_PAT
```

It installs, in order: the notification receiver and config, kube-prometheus-stack (as an Argo CD Application), ServiceMonitors and alert rules, Image Updater, its Git secret and `ImageUpdater` resource, then `demo-dev`, `demo-staging` and `demo-prod`.

```bash
argocd app list                               # all Synced / Healthy after a few minutes
curl http://demo-dev.localhost:8080/          # {"version":"sha-...", ...}
curl http://demo-staging.localhost:8080/      # {"version":"1.0.0", ...}
curl http://demo-prod.localhost:8080/         # {"version":"1.0.0", ...}
```

### B3. Watch Image Updater promote a release to staging

```bash
# change something visible, e.g. the "app" field in app/app.py, then:
git commit -am "demo: v1.1.0" && git push
git tag v1.1.0 && git push origin v1.1.0
kubectl -n argocd logs -f deploy/argocd-image-updater-controller
```

Within a few minutes of CI finishing you'll see it find `1.1.0`, then a commit by Image Updater appears in GitHub changing `deploy/overlays/staging/kustomization.yaml`. Argo CD syncs it and `curl http://demo-staging.localhost:8080/` shows `1.1.0`.

Things to notice in `argocd/image-updater/imageupdater-staging.yaml`:

- `updateStrategy: semver` with constraint `^1.0`: it never jumps to `2.0.0` by itself. Use `newest-build` to follow every build, or `digest` to track a moving tag like `latest`.
- `allowTags`: CI also pushes moving tags `1` and `1.1`; only full `x.y.z` tags count.
- `method: git:secret:...`: write-back to Git. The other method, `argocd`, only patches the live Application; it's quicker but Git no longer says what runs, so avoid it.
- For prod-like environments Image Updater can open a pull request instead of pushing (`gitConfig.pullRequest.github`). Try it as an extra.

### B4. Promote to prod through a pull request

GitHub → **Actions** → `step4-promote-prod` → **Run workflow**. It opens a PR changing prod's tag to staging's. Review the diff, merge, and watch `demo-prod` sync. To roll back, revert the PR.

## Part C: Notifications (30 min)

Argo CD ships a notifications controller. You configure three things in `argocd-notifications-cm`:

- **services**: where messages go. Here: `webhook.lab-receiver` (in-cluster, no account needed) and `slack`.
- **triggers**: when to send. `on-sync-failed`, `on-health-degraded`, `on-deployed` (same conditions as the official catalog; `oncePer` stops repeats for the same commit).
- **templates**: what to send.

Apps subscribe with annotations (see `argocd/apps/*.yaml`):

```yaml
notifications.argoproj.io/subscribe.on-sync-failed.lab-receiver: ""
notifications.argoproj.io/subscribe.on-sync-failed.slack: argocd-alerts
```

Try it:

```bash
kubectl -n argocd-lab-tools logs -f deploy/notification-receiver   # leave running
./step-4-production/scripts/drill.sh bad-image dev                 # pushes a tag that doesn't exist
```

You'll see a `health-degraded` event a few minutes later (pods stuck in `ImagePullBackOff`). Fix it with RUNBOOK section 4 and you'll get a `deployed` event.

**Add Slack (optional):** create a Slack app with the `chat:write` scope, install it, invite it to `#argocd-alerts`, then:

```bash
kubectl -n argocd patch secret argocd-notifications-secret --type merge \
  -p '{"stringData":{"slack-token":"xoxb-..."}}'
```

and uncomment the two `slack` annotations in `argocd/apps/*.yaml`, commit and push. Teams, email, PagerDuty, Opsgenie and GitHub commit statuses work the same way, see the Argo CD notification services docs.

Debug with `kubectl -n argocd logs deploy/argocd-notifications-controller`.

## Part D: Monitoring and alerts (45 min)

kube-prometheus-stack is installed **by Argo CD** (`argocd/monitoring/kube-prometheus-stack.yaml`), so the platform is GitOps-managed too. Two details that bite people:

- `ServerSideApply=true`: the Prometheus Operator CRDs are too large for normal `kubectl apply`.
- `*SelectorNilUsesHelmValues: false`: without it Prometheus ignores ServiceMonitors that don't carry the chart's `release` label.

Open **Grafana** at http://grafana.localhost:8080 (`admin` / `admin`). Folder **Argo CD** has the official dashboard: app health and sync status, sync activity, reconciliation time, Git request rates.

Useful queries in **Explore**:

```promql
argocd_app_info                                   # one series per app with health/sync labels
sum by (name, phase) (increase(argocd_app_sync_total[1h]))
histogram_quantile(0.95, sum by (le) (rate(argocd_app_reconcile_bucket[5m])))
sum by (namespace, status) (rate(demo_http_requests_total[5m]))
```

Alerts are in `argocd/monitoring/extras/prometheus-rules.yaml`: app OutOfSync for 15 min, app Degraded, sync failed, Argo CD component down, and demo-app error rate above 5%. Each one links to the matching RUNBOOK section. Alertmanager sends them to the same lab receiver, so the receiver log shows both Argo CD notifications and Prometheus alerts.

Try the error-rate alert:

```bash
./step-4-production/scripts/drill.sh errors staging     # FAIL_RATE=0.5, self-heal paused
./step-4-production/scripts/drill.sh traffic staging    # leave running ~3 minutes
```

Watch it go Pending then Firing at http://localhost:9090/alerts after `kubectl -n monitoring port-forward svc/kube-prometheus-stack-prometheus 9090`. Then follow RUNBOOK section 4.

**Notifications vs alerts:** Argo CD notifications tell you about *deploy events* (this sync failed). Prometheus alerts tell you about *states over time* (this app has been degraded for 5 minutes, error rate is high). You want both.

## Part E: Practice the runbook (30 min)

Do each drill, then follow [RUNBOOK.md](RUNBOOK.md) to fix it without looking at the answer:

| Drill | Command | Runbook section |
|---|---|---|
| Someone scales by hand | `drill.sh drift prod` | 1 (and watch self-heal undo it) |
| A release can't start | `drill.sh bad-image dev` | 2, then 4 |
| A release returns errors | `drill.sh errors staging` + `traffic` | 4 |
| Argo CD can't reach Git | `kubectl -n argocd scale deploy argocd-repo-server --replicas=0` | 5 |

## Production checklist (take this to work)

- [ ] Argo CD installed in HA mode (`ha/install.yaml` or Helm `redis-ha`, 2+ replicas of server and repo-server), pinned version, upgrade plan
- [ ] SSO for humans, no shared `admin` (disable it), RBAC via Projects (step 3)
- [ ] Repo and registry credentials from a secret manager (step 3), scoped and rotated; GitHub App instead of PATs
- [ ] Every environment's image tag changes only through Git; prod only through reviewed PRs
- [ ] Images built once, promoted by tag (never rebuilt per environment), scanned, ideally signed (cosign) and verified
- [ ] Auto-sync with self-heal and prune where safe; sync windows for prod freezes
- [ ] Notifications for sync-failed and degraded on every prod app, routed to the owning team
- [ ] Prometheus scraping Argo CD; alerts with runbook links; a Grafana dashboard
- [ ] Argo CD itself backed up (`argocd admin export`) or fully reproducible from Git (App of Apps)
- [ ] A runbook people have actually practiced

## Clean up

```bash
kubectl -n argocd delete applications -l lab-step=4     # finalizers remove what they deployed
kubectl -n argocd delete imageupdater demo-staging
kubectl delete -n argocd -f https://raw.githubusercontent.com/argoproj-labs/argocd-image-updater/v1.5.1/config/install.yaml
kubectl delete ns argocd-lab-tools
```

## Sources

- Argo CD Image Updater docs (v1.x, `ImageUpdater` CRD): https://argocd-image-updater.readthedocs.io/en/stable/
- Argo CD notifications: https://argo-cd.readthedocs.io/en/stable/operator-manual/notifications/
- Argo CD metrics: https://argo-cd.readthedocs.io/en/stable/operator-manual/metrics/
- kube-prometheus-stack chart: https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack
