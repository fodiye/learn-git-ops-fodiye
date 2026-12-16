# Step 3 exercises

Do them in order; each one builds on the README part named in brackets. Every lab ends with a question to answer for yourself. If you can answer it, you've got the idea.

Run commands from `step-3-enterprise/` unless a lab says otherwise.

---

## Lab 1. Watch a bootstrap (Part 1)

1. If you already bootstrapped, tear it down first: `argocd app delete root --cascade` and wait until `argocd app list` shows no storefront apps.
2. Open the UI on the Applications page, then:
   ```bash
   kubectl apply -f argocd/projects/platform.yaml -f bootstrap/root-app.yaml
   ```
3. Open `root` and watch the resources appear. Note the order.

**Question:** why is the `platform` project applied by hand when `root` also manages it?

---

## Lab 2. Promote to prod (Part 2)

Prod runs podinfo `6.7.0`, dev and staging run `7.0.0`.

1. In `apps/storefront/overlays/prod/kustomization.yaml` change `newTag: "6.7.0"` to `"7.0.0"`. Commit and push.
2. `argocd app get storefront-prod`: it goes `OutOfSync` but nothing changes in the cluster.
3. `argocd app diff storefront-prod` to review, then `argocd app sync storefront-prod`.
4. Open http://storefront-prod.localhost:8080 and check the version on the page.

**Question:** what would you change so that a promotion is a pull request reviewed by someone else, instead of an edit on `main`?

---

## Lab 3. Add a QA environment (Parts 1 and 2)

1. Platform side: add `storefront-qa` to `argocd/platform/namespaces.yaml` and copy one quota + limit range block in `argocd/platform/quotas.yaml`.
2. Team side: `cp -r apps/storefront/overlays/staging apps/storefront/overlays/qa`, then set `env: qa` in its `env.yaml`, and in its `kustomization.yaml` change the message, the colour and the host to `storefront-qa.localhost`.
3. Commit and push both. Watch `storefront-qa` appear without anyone writing an Application.

**Question:** you had to touch two folders. Who would own each one at a company, and how would you enforce it?

---

## Lab 4. Hit a guard rail (Part 3)

1. Create `apps/storefront/overlays/dev/quota-hack.yaml`:
   ```yaml
   apiVersion: v1
   kind: ResourceQuota
   metadata:
     name: bigger-quota
   spec:
     hard:
       requests.cpu: "64"
   ```
   and add `- quota-hack.yaml` under `resources:` in that overlay's `kustomization.yaml`. Push.
2. `argocd app get storefront-dev`: read the error.
3. Remove the file and the line, push. If the app keeps retrying the old commit: `argocd app terminate-op storefront-dev`.
4. Bonus: try a `ClusterRole` instead. Same result, different reason (cluster-scoped).

**Question:** the developer had `sync` rights on dev. Why didn't that let them create the quota?

---

## Lab 5. Self-healing App of Apps (Part 1)

1. `kubectl -n argocd delete application storefront-dev`. Watch: the ApplicationSet recreates it within seconds.
2. `kubectl -n argocd delete application sealed-secrets`. Watch: `root` recreates it (self-heal).
3. `kubectl -n argocd delete applicationset storefront`. What happens to the three apps? To the pods? (Hint: `preserveResourcesOnDeletion`.) `root` brings it back anyway.

**Question:** if someone deletes a file under `argocd/` by mistake and the PR gets merged, what gets deleted?

---

## Lab 6. RBAC as three different people (Part 4)

1. `./scripts/check-rbac.sh`: all `ok`.
2. Add one line to the test cases at the bottom of the script: `yes bob get logs team-storefront/storefront-dev`. Run it again.
3. Apply users and policy (README Part 4), then log in as **alice**:
   - sync dev: works
   - sync prod: denied
   - delete dev: denied
   - restart the dev deployment from the UI (app > deployment > ⋮ > Restart): works
4. Log in as **bob**: can you see the apps? Sync anything?
5. Make alice a release manager: change `g, alice, role:storefront-developer` to `role:storefront-release-manager`, apply, try prod again.
6. Log back in as admin.

**Question:** why is there no `deny` line for alice on prod?

---

## Lab 7. A CI token that can't touch prod (Part 3)

```bash
TOKEN=$(argocd proj role create-token team-storefront ci-deployer --expires-in 1h --token-only)
ARGOCD_AUTH_TOKEN=$TOKEN argocd app sync storefront-dev --server argocd.localhost:8080 --plaintext --grpc-web      # works
ARGOCD_AUTH_TOKEN=$TOKEN argocd app sync storefront-prod --server argocd.localhost:8080 --plaintext --grpc-web     # denied
ARGOCD_AUTH_TOKEN=$TOKEN argocd app list --server argocd.localhost:8080 --plaintext --grpc-web                    # what does it see?
argocd proj role list-tokens team-storefront ci-deployer
```

**Question:** what is the advantage of a project role token over a local user called `ci` with a password?

---

## Lab 8. Seal a secret, then try to steal it (Part 5)

1. `./scripts/seal-secret.sh dev`, commit, push. Restart the dev deployment, then `curl -s http://storefront-dev.localhost:8080/env | grep API_TOKEN`.
2. Copy the dev sealed file into the staging overlay, change `namespace: storefront-dev` to `storefront-staging` in it, add it to staging's `kustomization.yaml`, push.
3. `kubectl -n kube-system logs deploy/sealed-secrets-controller | tail`: why did it refuse?
4. Revert step 2 and seal staging properly with `./scripts/seal-secret.sh staging`.
5. Back up the sealing key (README Part 5). Keep it out of the repo.

**Question:** your laptop dies and you recreate the k3d cluster from scratch. What happens to the sealed secrets in Git, and what are your two options?

---

## Lab 9. Change freeze (Part 3)

1. In `argocd/projects/team-storefront.yaml`, change the window so it covers **now** (e.g. `schedule: "0 * * * *"`, `duration: 1h`, and `timeZone` to yours). Push.
2. `argocd proj windows list team-storefront`, then try `argocd app sync storefront-prod`.
3. Set `manualSync: true`, push, try again.
4. Put the original window back.

**Question:** why might a company allow manual syncs during a freeze but block automatic ones?

---

## Lab 10 (optional). GitHub SSO (Part 6)

1. Do README Part 6.
2. Log in with GitHub in a private browser window. What do you see before you add yourself to the RBAC file?
3. Add `g, <your-github-email>, role:storefront-viewer`, apply, reload. Then switch to `role:admin`.
4. If you have a GitHub org with a team: turn on `orgs:`, map the team in RBAC, and remove your e-mail line.

**Question:** once SSO works, what would you do with the local `admin` user, `alice` and `bob`?
