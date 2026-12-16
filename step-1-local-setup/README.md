# Step 1: Local setup (k3d + Argo CD)

**Level:** Beginner · **Time:** about 45 minutes

By the end you will have a 3-node Kubernetes cluster on your laptop, Argo CD installed from a pinned
version, the UI and CLI working, and a first app deployed from Git that you sync, break and repair.

## Files

| Path | What it is |
|---|---|
| `k3d/cluster.yaml` | k3d cluster `argocd-lab` (1 server, 2 agents), ports 8080/8443 mapped to Traefik |
| `argocd/kustomization.yaml` | Argo CD **v3.6.7** install, pinned, plus lab patches |
| `argocd/argocd-cmd-params-cm.yaml` | Runs the API server in HTTP mode behind Traefik (lab only) |
| `argocd/ingress.yaml` | UI at `http://argocd.localhost:8080` |
| `apps/guestbook.yaml` | First `Application`, sourced from `argoproj/argocd-example-apps` |
| `scripts/up.sh` / `scripts/down.sh` | Create everything / delete everything |

## Prerequisites

- Docker (Docker Desktop, OrbStack, Colima or Docker Engine), with about 4 GB RAM free
- `k3d` v5.x: `brew install k3d` or `curl -s https://raw.githubusercontent.com/k3d-io/k3d/main/install.sh | bash`
- `kubectl`: `brew install kubectl` or see kubernetes.io/docs/tasks/tools
- `argocd` CLI: `brew install argocd` or download from the Argo CD GitHub releases page

Check: `docker info >/dev/null && k3d version && kubectl version --client && argocd version --client`

## Quick start (one command)

```bash
cd step-1-local-setup
./scripts/up.sh
```

It prints the UI URL, the `admin` password and the CLI login line. Then jump to **3. Deploy the first app**.
The sections below do the same thing by hand, which is what you should do the first time to learn each piece.

## 1. Create the cluster

```bash
k3d cluster create --config k3d/cluster.yaml
kubectl get nodes            # 3 nodes, Ready
kubectl config current-context   # k3d-argocd-lab
```

k3d runs k3s inside Docker containers. k3s ships Traefik as its ingress controller, and the `ports` block
forwards host port 8080 to Traefik, so any Ingress you create is reachable at `http://<host>.localhost:8080`.

## 2. Install Argo CD

```bash
kubectl apply -k argocd/ --server-side --force-conflicts
kubectl -n argocd get pods -w        # wait until all are Running (Ctrl+C to stop)
```

Why these choices:

- **Pinned version via Kustomize.** The install manifest is referenced at tag `v3.6.7`, not `stable`. You
  upgrade by changing one line and re-applying, which is how you will manage it at work too.
- **`--server-side`** is required: some Argo CD CRDs (ApplicationSet) are too large for client-side apply.
- **`server.insecure: "true"`** lets Traefik serve the UI over plain HTTP. Lab only; step 4 covers TLS.

What got installed (worth a look with `kubectl -n argocd get deploy,sts,svc`):

| Component | Role |
|---|---|
| `argocd-server` | API + web UI |
| `argocd-repo-server` | Clones Git repos and renders manifests (plain YAML, Helm, Kustomize) |
| `argocd-application-controller` | Compares desired (Git) vs live (cluster) state and syncs |
| `argocd-applicationset-controller` | Generates Applications from templates (step 3) |
| `argocd-dex-server` | SSO broker (step 3) |
| `argocd-redis` | Cache |
| `argocd-notifications-controller` | Slack/email/webhook notifications (step 4) |

If you changed `server.insecure` after the server had started, restart it: `kubectl -n argocd rollout restart deploy/argocd-server`.

### Open the UI

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
```

Browse to **http://argocd.localhost:8080**, log in as `admin` with that password.

If `argocd.localhost` does not resolve on your machine, either add `127.0.0.1 argocd.localhost` to
`/etc/hosts`, or skip the Ingress: `kubectl -n argocd port-forward svc/argocd-server 8081:80` and use http://localhost:8081.

### Log in with the CLI

```bash
argocd login argocd.localhost:8080 --username admin --password '<password>' --plaintext --grpc-web
argocd account update-password      # change it, then:
kubectl -n argocd delete secret argocd-initial-admin-secret   # Argo CD's recommended cleanup
argocd cluster list                 # shows https://kubernetes.default.svc (in-cluster)
```

`--plaintext` matches the HTTP-only lab setup; `--grpc-web` lets the CLI work through Traefik.

## 3. Deploy the first app

```bash
kubectl apply -f apps/guestbook.yaml
argocd app get guestbook       # Sync Status: OutOfSync, Health: Missing
```

The Application is declarative: it is just a Kubernetes object that says "render `guestbook/` from this
repo and make namespace `guestbook` match it". Nothing is deployed yet because there is no sync policy.

```bash
argocd app sync guestbook
argocd app wait guestbook --health
kubectl -n guestbook get all
kubectl -n guestbook port-forward svc/guestbook-ui 8082:80   # http://localhost:8082
```

You can do the same from the UI: open the `guestbook` tile, click **Sync**, and explore the resource tree.

## Exercises

Do these in order; each teaches one core Argo CD idea.

1. **Drift detection.** `kubectl -n guestbook scale deploy/guestbook-ui --replicas=3`.
   Run `argocd app get guestbook` and `argocd app diff guestbook`. The app is now **OutOfSync**: Git says 1 replica.
   Run `argocd app sync guestbook` and watch it go back to 1.
2. **Manual change vs Git.** Delete the Service: `kubectl -n guestbook delete svc guestbook-ui`.
   Health and sync status change; sync again to restore it.
3. **Auto-sync and self-heal.** Turn them on:
   ```bash
   argocd app set guestbook --sync-policy automated --self-heal --auto-prune
   ```
   Repeat exercise 1. Within seconds Argo CD scales it back on its own. This is GitOps: Git is the only
   way to change the app. (Self-heal reacts in about 5 seconds; Git polling is every 3 minutes by default.)
4. **History and rollback.** `argocd app history guestbook`. Rollback (`argocd app rollback guestbook <ID>`)
   only works with auto-sync **off**, a common surprise. Turn it off with `argocd app set guestbook --sync-policy none`,
   then try it. In step 2 you will roll back the GitOps way: `git revert`.
5. **Declarative vs imperative.** Exercise 3 changed the live Application object, so it no longer matches
   `apps/guestbook.yaml`. Compare `kubectl -n argocd get app guestbook -o yaml` with the file. In step 3 you will
   manage Applications themselves from Git (App of Apps) so this cannot happen.
6. **Clean up the app.** `kubectl delete -f apps/guestbook.yaml`. The finalizer makes Argo CD delete the
   deployed resources too. Check `kubectl get ns guestbook`.

## Troubleshooting

| Symptom | Fix |
|---|---|
| `k3d cluster create` hangs or fails | Docker not running, or ports 8080/8443 in use: change the host side in `k3d/cluster.yaml` |
| `metadata.annotations: Too long` on install | You forgot `--server-side` |
| UI shows 404 from Traefik | Pods not ready yet, or wrong host: must be `argocd.localhost` |
| UI redirect loop / "too many redirects" | `server.insecure` not applied: `kubectl -n argocd rollout restart deploy/argocd-server` |
| CLI: `transport: error while dialing` | Add `--grpc-web --plaintext`, or use the port-forward route |
| App stuck `Unknown` / `ComparisonError` | `kubectl -n argocd logs deploy/argocd-repo-server`: usually Git access or network |

## Tear down

```bash
./scripts/down.sh      # k3d cluster delete argocd-lab
```

## What you learned

- Argo CD's components and what each does
- An `Application` = source (repo + path + revision) + destination (cluster + namespace) + sync policy
- Sync status (Synced / OutOfSync) vs health status (Healthy / Progressing / Degraded / Missing)
- Manual sync, automated sync, self-heal, prune, rollback and why rollback conflicts with auto-sync

**Next: step 2** puts your own app's manifests in your own repo and drives everything from Git.
