# Argo CD application runbook

A short on-call runbook for apps deployed with Argo CD. It is written for this lab (`demo-dev`, `demo-staging`, `demo-prod`) but every section works at work: replace the app and namespace names.

**Golden rule: fix it in Git.** Argo CD with self-heal will undo any `kubectl edit` you make. The fastest safe fix is almost always `git revert` and push. Manual changes are a last resort, and only after you turn off auto-sync for that app.

## 0. First two minutes

```bash
APP=demo-prod; NS=demo-prod
argocd app get $APP                        # sync status, health, last operation, conditions
argocd app history $APP                    # what was deployed, when, which Git revision
argocd app diff $APP                       # live vs Git (empty = in sync)
kubectl -n $NS get pods,events --sort-by=.lastTimestamp | tail -20
git log --oneline -5 -- step-4-production/deploy/overlays/${APP#demo-}   # who changed what
```

Answer three questions before you act:

1. **What changed?** A new commit (image tag or config)? Nothing in Git, but the cluster changed?
2. **Is it one app or all apps?** All apps failing usually means Argo CD or Git, not your app (section 5).
3. **Is prod affected?** If yes, roll back first (section 4) and investigate after.

| Alert or symptom | Go to |
|---|---|
| `ArgoCDAppOutOfSync`, app shows OutOfSync for a long time | 1 |
| `ArgoCDAppDegraded`, pods crash or don't start | 2 |
| `ArgoCDSyncFailed`, sync shows Failed or Error | 3 |
| `DemoAppHighErrorRate`, users see errors after a release | 4 |
| `ArgoCDComponentDown`, every app is Unknown or ComparisonError | 5 |
| New image was pushed but the environment didn't update | 6 |

## 1. App OutOfSync

**Meaning:** what runs differs from Git and Argo CD hasn't fixed it.

1. `argocd app diff $APP`: see exactly which fields differ.
2. Typical causes:
   - **Auto-sync is off** (someone paused it): `argocd app get $APP | grep -i "sync policy"`. Re-enable with `argocd app set $APP --sync-policy automated --self-heal --auto-prune`.
   - **Sync keeps failing**: go to section 3.
   - **A field is changed by a controller** (HPA changes `replicas`, a webhook injects a sidecar): this is constant "drift". Tell Argo CD to ignore it with `ignoreDifferences` in the Application (and `RespectIgnoreDifferences=true`), or remove the field from Git.
   - **Someone ran kubectl edit** with self-heal off: decide if the change is wanted. If yes, put it in Git. If no, `argocd app sync $APP`.
3. Done when `argocd app get $APP` shows `Synced`.

## 2. App Degraded or Missing

**Meaning:** sync worked, but the resources aren't healthy.

```bash
kubectl -n $NS get pods
kubectl -n $NS describe pod <pod> | tail -20     # Events at the bottom
kubectl -n $NS logs <pod> --previous             # logs of the crashed container
```

| Pod state | Usual cause | Fix |
|---|---|---|
| `ImagePullBackOff` / `ErrImagePull` | Tag doesn't exist, or registry needs credentials | Check the tag in the overlay against GHCR. Bad tag: roll back (section 4). Private image: add the pull secret. |
| `CrashLoopBackOff` | App fails on start: config, missing secret, bad code | Read `logs --previous`. If it came with a release: roll back (section 4). |
| `Running` but not `Ready` | Readiness probe fails | `kubectl -n $NS port-forward deploy/demo-app 8080` and `curl localhost:8080/readyz`. |
| `Pending` | Not enough CPU/memory, or a PVC can't bind | `kubectl describe pod` Events; lower requests or add nodes. |
| `Missing` (no pods) | Resource deleted, or excluded | `argocd app sync $APP`. |

Because the Deployment uses `maxUnavailable: 0`, a broken release usually leaves the **old pods still serving**. Users may be fine while you fix it calmly.

## 3. Sync failed

```bash
argocd app get $APP --show-operation              # the error message
argocd app manifests $APP --source git | head     # can Argo CD render the manifests?
```

| Error mentions | Cause | Fix |
|---|---|---|
| `kustomize build` / `helm template` failed | Broken YAML or values in the last commit | Fix or `git revert` the commit. Test locally with `kustomize build <path>`. |
| `the server could not find the requested resource` / no matches for kind | A CRD isn't installed yet | Install the CRD first, or add `SkipDryRunOnMissingResource=true`; use sync waves to order things. |
| `is invalid` / `field is immutable` | E.g. changed a Deployment selector or a Job | Change it back, or delete and recreate that resource (sync with `--replace` only if you understand the impact). |
| `forbidden` / `not permitted in project` | AppProject or RBAC blocks it | Check the Project's allowed repos, destinations, and resource kinds (step 3). |
| `authentication required` / `repository not found` | Repo credentials expired | `argocd repo list`; update the credentials. |

After fixing, `argocd app sync $APP` (or wait for auto-sync, up to 3 minutes; push a webhook to make it instant).

## 4. Bad release: roll back

**Preferred: revert in Git.** Keeps Git as the truth, works with auto-sync, leaves an audit trail.

```bash
git log --oneline -5 -- step-4-production/deploy/overlays/prod
git revert <bad-commit> && git push       # prod: open a PR and merge it
argocd app sync $APP                       # optional: don't wait for the poll
argocd app wait $APP --health --timeout 300
```

For staging, also stop Image Updater from re-applying the bad version: delete or retag the image, or add the bad tag to `ignoreTags` in the `ImageUpdater` resource. For dev, the next push to `main` overwrites the tag anyway.

**Emergency: roll back in Argo CD** (when Git is unreachable, or you need it in seconds):

```bash
argocd app set $APP --sync-policy none     # rollback refuses to run with auto-sync on
argocd app history $APP                    # pick the last good ID
argocd app rollback $APP <ID>
```

The app now shows OutOfSync **on purpose**. Do the Git revert as soon as you can, then turn auto-sync back on: `argocd app set $APP --sync-policy automated --self-heal --auto-prune`. Don't leave an app with auto-sync off: write it in the incident notes.

**Done when:** app is Synced and Healthy, error rate is back to normal in Grafana, and Git shows the good version.

## 5. Argo CD itself is unhealthy

Symptoms: many apps `Unknown` or `ComparisonError`, UI slow or down, `ArgoCDComponentDown`.

```bash
kubectl -n argocd get pods
kubectl -n argocd logs deploy/argocd-repo-server --tail=50          # Git and manifest rendering
kubectl -n argocd logs statefulset/argocd-application-controller --tail=50
argocd repo list                                                     # connection state per repo
```

| Component | When it's down |
|---|---|
| `argocd-repo-server` | No manifests can be rendered: every app ComparisonError. Check Git access and memory (OOMKilled). |
| `argocd-application-controller` | Nothing syncs or heals; status goes stale. |
| `argocd-server` | UI/CLI down, but **syncing keeps working**. Not an outage for apps. |
| `argocd-redis` | Slow UI, cache misses; recovers on its own once back. |

Running apps keep running while Argo CD is down: Argo CD only deploys, it doesn't serve traffic. Fix Argo CD before forcing any manual deploy.

## 6. New image didn't reach the environment

Walk the chain from left to right and find the first broken link:

1. **CI**: did the workflow run and pass? (GitHub → Actions). Trivy can fail the build on a critical CVE.
2. **Registry**: does the tag exist? `docker manifest inspect ghcr.io/fodiye/argocd-demo-app:<tag>`
3. **Git**: did the overlay change?
   - dev: is there a `deploy(dev): ...` commit from the bot? If not, check the `bump-dev` job.
   - staging: `kubectl -n argocd logs deploy/argocd-image-updater-controller | grep -i demo`. Common: tag doesn't match `^1.0` or `allowTags`, Git secret expired, registry is private without `pullSecret`.
   - prod: was the promote PR merged?
4. **Argo CD**: did it see the commit? `argocd app get $APP` shows the revision. Force a refresh: `argocd app get $APP --refresh`.
5. **Cluster**: did pods roll? Section 2.

## After the incident

Write down, even for a lab drill: what alerted, what the cause was, how long until mitigated, and one change that would prevent it or catch it earlier (a test, an alert, a policy). Then make that change through a PR.
