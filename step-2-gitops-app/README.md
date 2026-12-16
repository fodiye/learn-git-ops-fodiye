# Step 2: Deploy your own app with GitOps

**Goal:** stop running `kubectl apply` by hand. You put your app's manifests in Git, Argo CD makes the cluster match Git, and you learn what happens when the two disagree.

**You need from step 1:** a k3d cluster with Argo CD installed, the `argocd` CLI logged in, and `kubectl` pointing at the cluster.

**Time:** about 2 to 3 hours including the exercises.

## What's in this folder

```
step-2-gitops-app/
├── manifests/plain/          # 1. plain Kubernetes YAML (ConfigMap, Deployment, Service)
├── helm/podinfo-app/         # 2. the same app as a small Helm chart, with dev/prod values files
├── kustomize/
│   ├── base/                 # 3. the same app as a Kustomize base...
│   └── overlays/{dev,prod}/  #    ...plus one overlay per environment
├── argocd-apps/              # the Argo CD Application objects that point at the folders above
│   ├── 01-plain-yaml.yaml        manual sync
│   ├── 02-helm-dev.yaml          auto sync
│   ├── 03-kustomize-dev.yaml     auto sync + prune + self-heal
│   └── 04-kustomize-prod.yaml    manual sync
├── scripts/
│   ├── set-repo-url.sh       # point the Applications at your own repo
│   └── open-app.sh           # port-forward an app so you can see it in a browser
├── EXERCISES.md              # hands-on labs: sync, drift, self-heal, prune, rollback
└── README.md                 # this guide
```

The app is [podinfo](https://github.com/stefanprodan/podinfo), a tiny web app made for demos. Its page shows a message, a background colour and its own version number, so you can *see* each change land. Swap in your own image once the flow makes sense.

## The mental model (read this first)

| Term | What it means |
|---|---|
| **Desired state** | What Git says should exist (the YAML in this repo at a given commit). |
| **Live state** | What is actually running in the cluster. |
| **Sync status** | `Synced` if live equals desired, `OutOfSync` if not. |
| **Health status** | `Healthy`, `Progressing`, `Degraded`, `Missing`. Says whether the app *works*, not whether it matches Git. |
| **Refresh** | Argo CD re-reads Git and compares (every ~3 minutes by default, or on demand). |
| **Sync** | Argo CD applies Git to the cluster. |
| **Auto-sync** | Sync automatically whenever Git changes. |
| **Self-heal** | Also sync when the *cluster* changes (someone ran `kubectl edit`). |
| **Prune** | Delete resources that were removed from Git. Off by default, for safety. |

The four Applications in `argocd-apps/` turn these on one at a time, so you can feel the difference:

| Application | Source | Auto-sync | Prune | Self-heal | Namespace |
|---|---|---|---|---|---|
| `podinfo-plain` | plain YAML | no | no | no | `gitops-plain` |
| `podinfo-helm` | Helm + `values-dev.yaml` | yes | no | no | `gitops-helm` |
| `podinfo-dev` | Kustomize dev overlay | yes | yes | yes | `gitops-dev` |
| `podinfo-prod` | Kustomize prod overlay | no | no | no | `gitops-prod` |

The dev-automatic / prod-manual split is a common real-world pattern: dev follows `main` instantly, prod changes wait for a human to press Sync.

## 1. Put the repo on GitHub

Argo CD pulls from a Git remote, so the files must be pushed somewhere it can reach.

```bash
cd learn-git-ops-fodiye           # the repo root, which contains step-2-gitops-app/
git remote -v                    # check where it points
git push -u origin main
```

If you forked or renamed the repo, point the Applications at it:

```bash
./step-2-gitops-app/scripts/set-repo-url.sh https://github.com/<you>/<repo>.git
git commit -am "Point Argo CD apps at my repo" && git push
```

### Private repo? Give Argo CD a read-only token

1. On GitHub: **Settings → Developer settings → Fine-grained tokens → Generate**. Limit it to this one repository, with **Contents: Read-only**. Nothing else.
2. Register the repo with Argo CD (you type the token, it is stored as a Secret in the `argocd` namespace):

```bash
argocd repo add https://github.com/<you>/learn-git-ops-fodiye.git \
  --username <you> --password <paste-token-here>
argocd repo list        # STATUS should be Successful
```

Public repos need no credentials. (Step 3 covers better options: deploy keys, GitHub App auth, and keeping these secrets in Git safely.)

## 2. Check the manifests render before Argo CD sees them

A broken render shows up in Argo CD as `ComparisonError`. Catch it locally first:

```bash
cd step-2-gitops-app
kubectl kustomize kustomize/overlays/dev           # Kustomize is built into kubectl
kubectl kustomize kustomize/overlays/prod
helm template podinfo helm/podinfo-app -f helm/podinfo-app/values-dev.yaml
kubectl apply --dry-run=server -f manifests/plain -n default   # optional server-side check
```

This is exactly what Argo CD does internally: it renders the folder to plain YAML, then diffs it against the cluster.

## 3. Create the Applications

Start with just the plain one:

```bash
kubectl apply -f argocd-apps/01-plain-yaml.yaml
argocd app get podinfo-plain
```

You should see `Sync Status: OutOfSync` and `Health Status: Missing`. Nothing is deployed yet because this app has no auto-sync. That is expected; Exercise 1 walks you through the first sync.

Then add the rest:

```bash
kubectl apply -f argocd-apps/
argocd app list
```

`podinfo-helm` and `podinfo-dev` sync on their own within a few seconds. `podinfo-prod` waits for you.

> **Note:** you applied these Application objects with `kubectl`, so they are not themselves managed by GitOps yet. Step 3 fixes that with the "App of Apps" pattern: one Application that deploys all the others from Git.

## 4. Look at the app

```bash
./scripts/open-app.sh plain     # http://localhost:8081
./scripts/open-app.sh helm      # http://localhost:8082
./scripts/open-app.sh dev       # http://localhost:8083
./scripts/open-app.sh prod      # http://localhost:8084  (after you sync it)
```

Each one shows its own colour and message. Keep one tab open while you do the exercises.

## 5. Plain YAML vs Helm vs Kustomize: when to use which

| | Plain YAML | Helm | Kustomize |
|---|---|---|---|
| Good for | one environment, learning, tiny apps | packaging an app for many users, third-party charts | your own app across several environments |
| How environments differ | copy the folder (gets messy fast) | one values file per env | one overlay per env, patching a shared base |
| Templating | none | Go templates, loops, conditionals | none: patches on real YAML |
| What Argo CD runs | nothing, applies as-is | `helm template` (no Helm release is stored in the cluster, so `helm list` shows nothing) | `kustomize build` |
| Watch out for | duplication | complex templates are hard to review | patch paths are easy to get wrong |

Many teams use **both**: Helm for third-party software (ingress controllers, databases), Kustomize overlays for their own services. Two details worth noticing in the files:

- **Config changes restart pods.** In Kustomize, `configMapGenerator` adds a content hash to the ConfigMap's name, so a new value means a new name and a rollout. In the Helm chart, the `checksum/config` annotation does the same job. Plain YAML has neither, so changing the ConfigMap alone does *not* restart the pods (Exercise 2 shows this).
- **Image tags are pinned.** Never deploy `:latest` with GitOps; Git can't tell you what is running if the tag moves. Dev runs `6.7.1`, prod runs `6.7.0`, and promoting is a one-line commit.

## 6. Do the exercises

Open **[EXERCISES.md](EXERCISES.md)**. In order:

1. First manual sync
2. Change Git, watch it deploy
3. Drift: change the cluster by hand
4. Self-heal: Argo CD undoes your change
5. Prune: delete from Git, delete from cluster
6. Rollback: two ways, and why `git revert` wins
7. A bad deploy and how to recover
8. Promote dev to prod
9. Bonus: ignore expected differences

## 7. Clean up

```bash
kubectl delete -f argocd-apps/      # the finalizer removes each app's resources too
kubectl get ns | grep gitops-       # namespaces stay; delete them if you like
kubectl delete ns gitops-plain gitops-helm gitops-dev gitops-prod
```

## Troubleshooting

| You see | Likely cause | Fix |
|---|---|---|
| `ComparisonError` / `repository not found` | wrong `repoURL`, or private repo without credentials | `argocd repo list`; re-run section 1 |
| `ComparisonError` mentioning kustomize or helm | the folder doesn't render | run the section 2 commands locally |
| Change pushed but app still `Synced` on old commit | Argo CD hasn't polled yet (~3 min) | `argocd app get <app> --refresh`, or click **Refresh** |
| `Progressing` forever | pods not becoming Ready | `kubectl -n <ns> describe pod`; often a bad image tag |
| `Degraded` | pods crashing or image can't be pulled | `kubectl -n <ns> get events --sort-by=.lastTimestamp` |
| Rollback refused: "auto-sync is enabled" | rollback would be undone instantly | disable auto-sync first (Exercise 6) |
| App stuck deleting | the finalizer is waiting on resources | `kubectl -n argocd get app <app> -o yaml`, check `status.conditions` |

## What you should be able to do after this step

- Explain the difference between *sync status* and *health status*.
- Deploy an app with plain YAML, Helm and Kustomize from Git.
- Choose manual vs automated sync, and say when to turn on prune and self-heal.
- Spot and fix drift, and roll back safely.

**Next: step 3**, enterprise patterns (App of Apps, ApplicationSets, Projects and RBAC, secrets).
