# Step 3: Enterprise Argo CD patterns

> **Level: Advanced (bigger step).** Plan on 4 to 6 hours, spread over a few sessions.

**Goal:** stop creating Applications one by one. You bootstrap a whole platform from **one** Application, generate one app per environment from a **template**, put **guard rails** around what a team may deploy, decide **who** may click Sync, keep **secrets** in Git safely, and log in with **GitHub**.

**You need from steps 1 and 2:**

- the k3d cluster with Argo CD running, `kubectl` pointing at it
- the UI at http://argocd.localhost:8080 and the `argocd` CLI logged in as `admin`
  (`argocd login argocd.localhost:8080 --username admin --plaintext --grpc-web`)
- this repo pushed to GitHub and added to Argo CD (`argocd repo list` shows it)

New tools for this step: `kubeseal` (part 5). Everything else you already have.

## What's in this folder

```
step-3-enterprise/
├── bootstrap/
│   └── root-app.yaml            # the ONE Application you apply by hand
├── argocd/                      # everything the root app syncs (App of Apps)
│   ├── projects/
│   │   ├── platform.yaml        # AppProject for the platform team (broad rights)
│   │   └── team-storefront.yaml # AppProject for an app team (guard rails, CI role, sync window)
│   ├── platform/
│   │   ├── namespaces.yaml      # storefront-dev / -staging / -prod
│   │   ├── quotas.yaml          # ResourceQuota + LimitRange per namespace
│   │   └── sealed-secrets.yaml  # Application: Sealed Secrets controller (Helm)
│   └── appsets/
│       └── storefront.yaml      # ApplicationSet -> storefront-dev / -staging / -prod
├── apps/storefront/             # the team's app (podinfo), Kustomize
│   ├── base/                    # Deployment, Service, Ingress
│   └── overlays/{dev,staging,prod}/
│       ├── kustomization.yaml   # image tag, replicas, colour, message, host per env
│       └── env.yaml             # read by the ApplicationSet, not by Kustomize
├── config/                      # Argo CD's own settings (applied with kubectl)
│   ├── argocd-rbac-cm.yaml      # roles and who gets them
│   ├── argocd-cm-local-users.yaml
│   └── argocd-cm-sso-github.yaml
├── scripts/
│   ├── set-repo-url.sh          # only if you use a different repo URL
│   ├── check-rbac.sh            # test the RBAC policy before applying it
│   ├── seal-secret.sh           # encrypt a secret for one environment
│   └── configure-sso.sh         # turn on GitHub login
├── examples/                    # not synced: External Secrets, multi-cluster, locking "default"
├── EXERCISES.md                 # hands-on labs for this step
└── README.md                    # this guide
```

The app is podinfo again, renamed **storefront** and owned by an imaginary "storefront" team, so nothing here clashes with the step 2 apps.

## The big picture

```
  you: kubectl apply root-app.yaml (once)
                 │
                 ▼
        ┌─────────────────┐   project: platform
        │ Application     │   syncs step-3-enterprise/argocd/ (recursive)
        │ root            │
        └────────┬────────┘
   wave -3       │  AppProjects: platform, team-storefront
   wave -2       │  Namespaces: storefront-dev / -staging / -prod
   wave -1       │  ResourceQuota + LimitRange, Application sealed-secrets
   wave  0       │  ApplicationSet storefront
                 ▼
        ┌─────────────────┐   git files generator: overlays/*/env.yaml
        │ ApplicationSet  │
        │ storefront      │
        └────────┬────────┘
     ┌───────────┼─────────────┐           project: team-storefront
     ▼           ▼             ▼
 storefront-dev  storefront-staging  storefront-prod
 auto-sync       auto-sync           MANUAL sync, change freeze at weekends
 podinfo 7.0.0   podinfo 7.0.0       podinfo 6.7.0  (promote it in the exercises)
```

| Pattern | What it solves | Where |
|---|---|---|
| **App of Apps** | One Application that creates other Applications. Rebuilding a cluster = one `kubectl apply`. | `bootstrap/`, `argocd/` |
| **ApplicationSet** | A template + a generator. N environments (or clusters, or teams) without copy-pasting N Applications. | `argocd/appsets/` |
| **Sync waves** | Order inside one sync: projects, then namespaces, then quotas, then apps. Lower number first. | `argocd.argoproj.io/sync-wave` annotations |
| **AppProject** | Guard rails: which repos, which clusters/namespaces, which kinds of objects, when (sync windows). | `argocd/projects/` |
| **RBAC** | Which person or group may view, sync, restart, delete which app. | `config/argocd-rbac-cm.yaml` |
| **Sealed Secrets** | Secrets in Git, encrypted so only the cluster can read them. | `argocd/platform/sealed-secrets.yaml`, `scripts/seal-secret.sh` |
| **SSO** | People log in with their company identity; RBAC follows their groups. | `config/argocd-cm-sso-github.yaml` |

Platform team vs app team is the split most companies use: the **platform** owns `argocd/` and `config/` (projects, namespaces, quotas, add-ons, RBAC), the **app team** owns `apps/storefront/`. In a real repo you enforce that with a `CODEOWNERS` file and branch protection.

## Part 0. Check the repo URL and push

Every `repoURL` in this step points to `https://github.com/fodiye/learn-git-ops-fodiye.git`, branch `main`. If you use another repo:

```bash
./scripts/set-repo-url.sh https://github.com/<you>/<repo>.git
```

Then commit and push this folder. Argo CD only sees what is on GitHub.

```bash
git add step-3-enterprise && git commit -m "Step 3: enterprise patterns" && git push
argocd repo list          # the repo must be there (private repo = credentials from step 2)
```

## Part 1. App of Apps: bootstrap everything from one Application

The root app lives in the `platform` project, and the project is itself managed by the root app. That's a chicken-and-egg problem, so the very first time you apply both by hand:

```bash
cd step-3-enterprise
kubectl apply -f argocd/projects/platform.yaml
kubectl apply -f bootstrap/root-app.yaml
```

Watch it unfold (UI: open `root`, then each child):

```bash
argocd app list
argocd app get root
kubectl get ns | grep storefront
kubectl get quota -A
```

Within a minute or two you should see `root`, `sealed-secrets`, `storefront-dev`, `storefront-staging` and `storefront-prod`.

How it works:

- `root` syncs `step-3-enterprise/argocd/` with `directory.recurse: true`. Every YAML file under it becomes a resource of `root`: AppProjects, Namespaces, quotas, an Application, an ApplicationSet.
- **Sync waves** order them (`-3` projects, `-2` namespaces, `-1` quotas and add-ons, `0` the ApplicationSet). Argo CD applies one wave, waits until it is healthy, then the next.
- `prune: true` on `root` means **deleting a file deletes the object**. Delete `argocd/platform/sealed-secrets.yaml`, push, and the controller is uninstalled. The `resources-finalizer` on child apps makes Argo CD also delete their workloads. That's powerful and dangerous; review deletions in PRs.
- Argo CD does **not** wait for a child *Application* to be healthy before moving on (child apps report Healthy as soon as they exist). Waves order the creation of Applications, not the readiness of what's inside them.

From now on, to add something to the cluster you add a file under `argocd/` and push. That's the whole point: the cluster can be rebuilt from Git with two commands.

## Part 2. ApplicationSet: one template, three environments

Open `argocd/appsets/storefront.yaml`. Three pieces:

1. **Generator.** The git *files* generator finds every `apps/storefront/overlays/*/env.yaml`. Each file becomes one set of parameters:

   ```yaml
   # overlays/prod/env.yaml
   env: prod
   autoSync: false
   ```

   plus built-ins such as `{{ .path.path }}` (the folder that holds the file).

2. **Template.** A normal Application spec with `{{ .env }}` placeholders: name `storefront-{{ .env }}`, path `{{ .path.path }}`, namespace `storefront-{{ .env }}`, project `team-storefront`.

3. **templatePatch.** Things a flat template can't say. Here: add `automated` sync **only** when `autoSync: true`. Dev and staging deploy on every push; prod waits for a human.

```bash
argocd appset get storefront
argocd app get storefront-prod     # OutOfSync / Missing until someone syncs it
argocd app sync storefront-prod
```

See it in a browser:

Each environment has an Ingress on the step 1 Traefik port:

```bash
open http://storefront-dev.localhost:8080       # green,  "storefront dev",     7.0.0
open http://storefront-staging.localhost:8080   # orange, "storefront staging", 7.0.0
open http://storefront-prod.localhost:8080      # red,    "storefront prod",    6.7.0
```

(`open` is macOS; on Linux use `xdg-open` or just paste the URL in a browser.)

Other generators you'll meet at work: `list` (hard-coded elements), `clusters` (one app per registered cluster, see `examples/multi-cluster-appset.yaml`), `git directories`, `scmProvider` and `pullRequest` (one preview env per open PR), and `matrix`/`merge` to combine them.

Safety settings used here:

- `goTemplateOptions: ["missingkey=error"]`: a typo in `env.yaml` stops generation instead of creating an app called `storefront-`.
- `preserveResourcesOnDeletion: true`: deleting the ApplicationSet removes the Application objects but leaves the pods running. Without it, one bad commit to the ApplicationSet can wipe every environment at once.

## Part 3. AppProjects: guard rails per team

`team-storefront` (in `argocd/projects/team-storefront.yaml`) means that whatever a developer commits, apps in this project can only:

| Rule | Setting |
|---|---|
| pull from this repo | `sourceRepos` |
| deploy to `storefront-*` namespaces on this cluster | `destinations` |
| create no cluster-wide objects (no CRDs, ClusterRoles, Namespaces) | `clusterResourceWhitelist: []` |
| never touch quotas or network policies | `namespaceResourceBlacklist` |
| not sync prod from Friday 18:00 to Monday 06:00 UTC | `syncWindows` |

The `platform` project, by contrast, may deploy anything anywhere. Only platform admins get to use it.

Try to break it (EXERCISES.md, lab 4): add a `ResourceQuota` to the dev overlay and push. The sync fails with:

```
resource :ResourceQuota is not permitted in project team-storefront
```

**Project roles** give machines a narrow identity. `ci-deployer` may sync dev and staging, nothing else:

```bash
argocd proj role create-token team-storefront ci-deployer --expires-in 24h
# CI then runs: ARGOCD_AUTH_TOKEN=<token> argocd app sync storefront-dev --server <argocd-host>
```

**Sync windows**: check what's active with `argocd proj windows list team-storefront`. If you practise at weekends, comment the window out (or move it) and push.

## Part 4. RBAC: who may do what

Argo CD's RBAC lives in the `argocd-rbac-cm` ConfigMap. Each line is either a permission or a membership:

```
p, <role>,  <resource>,   <action>, <project>/<app>, allow|deny
g, <user or SSO group>, <role>
```

This step defines three roles for the storefront team:

| Role | Can see | Can sync | Can restart pods |
|---|---|---|---|
| `role:storefront-viewer` | all storefront apps + logs | nothing | no |
| `role:storefront-developer` | same | dev, staging | yes |
| `role:storefront-release-manager` | same | dev, staging, **prod** | yes |

and `policy.default: ""`, so a user who matches no rule sees **nothing**. (Many tutorials use `role:readonly` as the default. That shows every app to everyone, which most companies don't want.)

1. Check the policy before applying it (runs `argocd admin settings rbac can` on the local file):

   ```bash
   ./scripts/check-rbac.sh
   ```

2. Create two local test users, give them passwords, apply the policy:

   ```bash
   kubectl -n argocd patch configmap argocd-cm --type merge --patch-file config/argocd-cm-local-users.yaml
   argocd account update-password --account alice      # asks for the admin password, then alice's
   argocd account update-password --account bob
   kubectl apply -f config/argocd-rbac-cm.yaml
   ```

3. Log in as each and try:

   ```bash
   argocd login argocd.localhost:8080 --username alice --plaintext --grpc-web
   argocd app list                                               # only storefront apps
   argocd account can-i sync applications 'team-storefront/storefront-dev'    # yes
   argocd app sync storefront-prod                               # permission denied
   ```

   Log back in as `admin` when done.

Good to know:

- The built-in `admin` user always keeps `role:admin`. At work, disable it once SSO works (`admin.enabled: "false"` in `argocd-cm`).
- Since Argo CD 3.0, `logs` and `exec` need their own permissions (see the `logs, get` line), and `update`/`delete` on an app no longer cover its resources automatically.
- Local users are for testing. Real people come through SSO (part 6), and `g,` lines then name their **groups**.
- `argocd admin settings rbac validate --policy-file config/argocd-rbac-cm.yaml` warns that `role:admin` is "not found in policies". That's expected, it is a built-in role.

## Part 5. Secrets in Git with Sealed Secrets

The problem: GitOps wants *everything* in Git, but a Kubernetes `Secret` is only base64, not encrypted.

Sealed Secrets: a controller in the cluster holds a private key. You encrypt with its **public** key (`kubeseal`) and commit the result, a `SealedSecret`. Only that controller can turn it back into a `Secret`.

The controller is already installed: the root app synced `argocd/platform/sealed-secrets.yaml` (Helm chart 2.22.0, controller 0.41.2, in `kube-system`).

1. Install `kubeseal` (same version as the controller):

   ```bash
   brew install kubeseal                         # macOS
   # Linux: download kubeseal-0.41.2-linux-amd64.tar.gz from
   # https://github.com/bitnami-labs/sealed-secrets/releases and put it on your PATH
   kubeseal --fetch-cert > /dev/null && echo "controller reachable"
   ```

2. Seal a token for dev (it asks for the value without echoing it):

   ```bash
   ./scripts/seal-secret.sh dev
   ```

   This writes `apps/storefront/overlays/dev/sealed-secret.yaml` and switches it on in that overlay's `kustomization.yaml`.

3. Commit and push. `storefront-dev` syncs the `SealedSecret`, the controller creates the `Secret storefront-secrets`, and the pod gets it as `API_TOKEN`:

   ```bash
   kubectl -n storefront-dev get sealedsecret,secret
   kubectl -n storefront-dev rollout restart deploy/storefront     # env vars are read at start-up
   curl -s http://storefront-dev.localhost:8080/env | grep API_TOKEN
   ```

   podinfo's `/env` page shows every environment variable. That's handy here, and it's also a reminder that a secret in an env var is visible to anything that can read the process environment.

Things that bite people:

- **Back up the sealing key.** If the cluster (or the controller's key) is lost, every `SealedSecret` in Git becomes unreadable. Recreating the k3d cluster = re-run `seal-secret.sh` for each env. Backup:
  `kubectl -n kube-system get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > sealing-key.yaml` (store it in a password manager, **never** in Git).
- A sealed secret is bound to its **namespace and name**. The dev file won't decrypt in staging. Seal once per environment.
- Rotating a value = seal again, commit, push.

**At work you may meet External Secrets Operator instead.** Secrets stay in a vault (AWS Secrets Manager, Azure Key Vault, Vault, ...) and Git holds only an `ExternalSecret` pointer. See `examples/external-secrets/`.

| | Sealed Secrets | External Secrets Operator |
|---|---|---|
| Where the secret lives | encrypted in Git | in an external vault |
| Needs a vault | no | yes |
| Rotation | re-seal and commit | change it in the vault, ESO refreshes |
| Good for | small teams, labs, few secrets | companies that already have a vault |

## Part 6. SSO basics: log in with GitHub

Argo CD ships with **Dex**, a small identity broker. You point Dex at GitHub (or Okta, Entra ID, Google, LDAP...), and Argo CD trusts Dex.

1. On GitHub: **Settings > Developer settings > OAuth Apps > New OAuth App**
   - Homepage URL: `http://argocd.localhost:8080`
   - Authorization callback URL: `http://argocd.localhost:8080/api/dex/callback`

   Copy the client ID and generate a client secret.

2. Run the script. It stores the secret in the `argocd-secret` Secret (never in Git), patches `argocd-cm` with `config/argocd-cm-sso-github.yaml` and restarts Dex and the API server:

   ```bash
   export GITHUB_CLIENT_ID=...  GITHUB_CLIENT_SECRET=...
   ./scripts/configure-sso.sh
   ```

3. Open http://argocd.localhost:8080 and click **LOG IN VIA GITHUB**. CLI: `argocd login argocd.localhost:8080 --sso --plaintext --grpc-web`.

4. You'll land with **no rights**: `policy.default` is empty. Give yourself a role by e-mail (your GitHub primary e-mail) in `config/argocd-rbac-cm.yaml`, then apply it:

   ```
   g, you@example.com, role:admin
   ```

   With a GitHub **organization**, uncomment `orgs:` in the SSO file. Dex then sends the user's teams as groups named `<org>:<team-slug>`, and the `g, my-github-org:...` lines in the RBAC file start to match. That's how it works at a company: RBAC names groups, the identity provider decides who is in them.

At work, the same two files change only in the connector block (`type: oidc` for Okta/Entra ID/Keycloak, or Argo CD's built-in `oidc.config` without Dex).

## Troubleshooting

| Symptom | Likely cause and fix |
|---|---|
| `storefront-*.localhost` doesn't open | Same as step 1: some systems don't resolve `*.localhost`. Add the host to `/etc/hosts`, or `kubectl -n storefront-dev port-forward svc/storefront 9898:9898`. |
| `root` shows `ComparisonError ... repository not found` | Repo not added or wrong URL. `argocd repo list`, then Part 0. |
| `sealed-secrets` stays `Unknown` | The cluster can't reach `bitnami.github.io`. `argocd app get sealed-secrets` shows the error. |
| No `storefront-*` apps appear | `kubectl -n argocd get appset storefront -o yaml`: read `status.conditions`. Usually a bad path in the generator or `missingkey` from a typo in `env.yaml`. |
| `resource :X is not permitted in project team-storefront` | Working as designed: that kind is blacklisted or cluster-scoped. Move it to `argocd/platform/` (platform owns it). |
| You pushed a fix but the app keeps failing on the **old** commit | A failing auto-sync retries the same revision until retries run out. `argocd app terminate-op storefront-dev`, then refresh. |
| `storefront-prod` sync is refused at the weekend | The sync window. `argocd proj windows list team-storefront`. |
| `permission denied` as alice/bob | Working as designed. `argocd account can-i <action> applications '<project>/<app>'` explains it. |
| Pods stuck in `Pending` with `exceeded quota` | The namespace quota. Lower replicas or raise the quota in `argocd/platform/quotas.yaml`. |
| `SealedSecret` exists but no `Secret` | Sealed for another cluster or namespace (e.g. after recreating k3d). Re-run `seal-secret.sh`. `kubectl -n kube-system logs deploy/sealed-secrets-controller` says why. |

## Clean up

```bash
argocd app delete root --cascade            # deletes root, its children and their workloads
kubectl -n argocd delete appset storefront   # if it survived (preserveResourcesOnDeletion keeps pods)
kubectl delete ns storefront-dev storefront-staging storefront-prod
kubectl -n argocd delete appproject team-storefront platform
```

## Take this to work: checklist

- [ ] Clusters rebuildable from Git: one bootstrap app per cluster (App of Apps)
- [ ] Environments and clusters generated by ApplicationSets, not copy-pasted
- [ ] `default` project locked down (`examples/lock-default-project.yaml`); every team has its own AppProject
- [ ] Platform owns namespaces, quotas, network policies, CRDs; teams can't create them
- [ ] `policy.default` empty or read-only by design; roles by SSO group; local `admin` disabled
- [ ] CI uses project-role tokens with expiry, not the admin password
- [ ] Prod: manual sync or a promotion process, plus sync windows for change freezes
- [ ] Secrets: Sealed Secrets (key backed up) or External Secrets; never plain `Secret` in Git
- [ ] `CODEOWNERS` on `argocd/` and `config/`; branch protection on `main`

## How these files were tested

On k3s v1.34 with Argo CD v3.6.7 (application controller, repo server and ApplicationSet controller) syncing from a Git copy of this folder: the root app synced all waves, the ApplicationSet generated the three apps with auto-sync on dev/staging only, a manual prod sync succeeded, a `ResourceQuota` pushed into the dev overlay was rejected by the project, and a SealedSecret made by `seal-secret.sh` synced into `storefront-dev`. `check-rbac.sh` passes 11 of 11 cases, `argocd admin settings validate` accepts the users and Dex config, and every manifest passes `kubeconform -strict`. Not tested there: pods actually running (the test sandbox can't start containers), the Sealed Secrets Helm chart download, and a live GitHub login.

Next: [Step 4, production readiness](../step-4-production/).
