# Step 2 exercises

Do these in order; each builds on the one before. Run commands from the **repo root** (`learn-git-ops-fodiye/`) unless noted. Keep the Argo CD UI open next to your terminal: watching the resource tree change is half the lesson.

Handy shortcuts:

```bash
export S=step-2-gitops-app
alias aget='argocd app get --refresh'      # re-read Git now instead of waiting ~3 min
```

---

## Exercise 1: First manual sync

**App:** `podinfo-plain` (manual sync)

1. Check the starting state:
   ```bash
   aget podinfo-plain
   ```
   You should see `OutOfSync` / `Missing`. Each resource is listed with status `OutOfSync`.
2. Preview what a sync would do:
   ```bash
   argocd app diff podinfo-plain
   ```
3. Sync and wait for it to be healthy:
   ```bash
   argocd app sync podinfo-plain
   argocd app wait podinfo-plain --health --timeout 120
   ```
4. Open it: `./$S/scripts/open-app.sh plain` → http://localhost:8081

**You should see:** `Synced` / `Healthy`, two pods, a blue page saying "Hello from plain YAML".

**Why it matters:** with manual sync, Git changes are *detected* automatically but only *applied* when someone says so. That's how many teams run production.

---

## Exercise 2: Change Git, watch it deploy

**App:** `podinfo-plain`

1. Edit `$S/manifests/plain/deployment.yaml`: change `replicas: 2` to `replicas: 3`.
2. Edit `$S/manifests/plain/configmap.yaml`: change the message to anything you like.
3. Commit and push:
   ```bash
   git commit -am "plain: 3 replicas, new message" && git push
   ```
4. `aget podinfo-plain`: it's `OutOfSync`. Run `argocd app diff podinfo-plain` to see exactly what changed.
5. `argocd app sync podinfo-plain`

**You should see:** 3 pods. But reload the page: **the message hasn't changed**. The ConfigMap was updated, but the running pods read their environment at start-up and nothing restarted them.

6. Fix it by restarting: `kubectl -n gitops-plain rollout restart deploy/podinfo`. Now the new message shows.

**Why it matters:** this is the classic plain-YAML trap. The Helm chart (`checksum/config` annotation) and Kustomize (`configMapGenerator` hash suffix) both make a config change trigger a rollout automatically. You'll confirm that in Exercise 8.

---

## Exercise 3: Drift, someone changes the cluster by hand

**Apps:** `podinfo-plain` (manual) and `podinfo-helm` (auto-sync, no self-heal)

1. Scale both by hand, as an engineer "fixing" something at 2 a.m. might:
   ```bash
   kubectl -n gitops-plain scale deploy/podinfo --replicas=6
   kubectl -n gitops-helm  scale deploy/podinfo --replicas=6
   ```
2. Wait a few seconds, then:
   ```bash
   aget podinfo-plain
   aget podinfo-helm
   argocd app diff podinfo-helm
   ```

**You should see:** both apps are `OutOfSync`, and the diff shows `replicas: 1` (Git) vs `6` (live). **Neither** app fixed it. `podinfo-helm` has auto-sync, but auto-sync only reacts to *new commits in Git*, not to changes in the cluster.

3. Try one more drift that Argo CD will **not** notice:
   ```bash
   kubectl -n gitops-helm label deploy/podinfo hotfix=true
   aget podinfo-helm     # still only complains about replicas
   ```
   Argo CD compares the fields that Git sets. A label Git never mentioned isn't drift in its eyes.

4. Put things back:
   ```bash
   argocd app sync podinfo-plain
   argocd app sync podinfo-helm
   kubectl -n gitops-helm label deploy/podinfo hotfix-    # remove the extra label
   ```

**Why it matters:** "OutOfSync" is your drift alarm. Without self-heal, drift sits there until a human acts. In step 4 you'll wire this alarm to Slack or email.

---

## Exercise 4: Self-heal, Argo CD undoes your change

**App:** `podinfo-dev` (auto-sync + prune + self-heal)

1. Watch the pods in a second terminal:
   ```bash
   kubectl -n gitops-dev get pods -w
   ```
2. Scale it by hand:
   ```bash
   kubectl -n gitops-dev scale deploy/podinfo --replicas=6
   ```
   **You should see:** extra pods start, then get terminated within seconds. Replicas go back to 1.
3. Be more destructive:
   ```bash
   kubectl -n gitops-dev delete deploy/podinfo
   kubectl -n gitops-dev delete svc/podinfo
   ```
   **You should see:** both come back almost immediately.
4. Look at what happened:
   ```bash
   argocd app get podinfo-dev        # see "Sync Status" and the last operation
   argocd app history podinfo-dev
   ```
   In the UI, open the app → **History and rollback** / the app's events: you'll see sync operations started by Argo CD itself.

**Why it matters:** with self-heal on, Git is the *only* way to change the app. `kubectl edit` becomes useless, which is the point: every change is reviewed, versioned and reversible. The trade-off is that emergency hand-fixes are reverted too, so in an incident you either commit the fix or temporarily disable self-heal (`argocd app set podinfo-dev --self-heal=false`).

---

## Exercise 5: Prune, deleting from Git

**Apps:** `podinfo-plain` (no prune) and `podinfo-dev` (prune)

1. Add a throwaway resource to both:
   ```bash
   cat > $S/manifests/plain/extra-cm.yaml <<'EOF'
   apiVersion: v1
   kind: ConfigMap
   metadata:
     name: delete-me
   data:
     hello: world
   EOF
   cp $S/manifests/plain/extra-cm.yaml $S/kustomize/overlays/dev/extra-cm.yaml
   ```
   Then add `- extra-cm.yaml` under `resources:` in `$S/kustomize/overlays/dev/kustomization.yaml`.
2. Commit, push, and sync the plain app:
   ```bash
   git add -A && git commit -m "add delete-me configmap" && git push
   aget podinfo-plain && argocd app sync podinfo-plain
   kubectl get cm delete-me -n gitops-plain; kubectl get cm delete-me -n gitops-dev   # both exist (dev may need ~3 min, or: aget podinfo-dev)
   ```
3. Now remove it from Git (delete both files and the `- extra-cm.yaml` line), commit and push.
4. Check both:
   ```bash
   aget podinfo-dev;   kubectl get cm delete-me -n gitops-dev     # gone
   aget podinfo-plain; kubectl get cm delete-me -n gitops-plain   # still there
   ```
   `podinfo-plain` is `OutOfSync` and the UI marks `delete-me` with a trash-can icon: **requires pruning**. A normal sync won't remove it.
5. Prune it explicitly:
   ```bash
   argocd app sync podinfo-plain --prune
   ```

**Why it matters:** prune is off by default because deleting is the dangerous direction. A bad commit that moves files around could otherwise delete a database. Turn prune on where you trust your review process (dev) and think twice in prod.

---

## Exercise 6: Rollback, two ways

**App:** `podinfo-helm` (auto-sync)

First, ship a "release":

1. In `$S/helm/podinfo-app/values-dev.yaml` add:
   ```yaml
   image:
     tag: "6.7.1"
   ```
   and change `ui.message` to `"Helm / dev v6.7.1"`. Commit and push.
2. `aget podinfo-helm`, wait until `Synced` / `Healthy`, then open http://localhost:8082 (`./$S/scripts/open-app.sh helm`). The page shows version 6.7.1.

### Way A: Argo CD rollback (the button)

3. Try it:
   ```bash
   argocd app history podinfo-helm          # note the ID of the previous revision
   argocd app rollback podinfo-helm <ID>
   ```
   **It's refused**: rollback isn't allowed while auto-sync is on, because auto-sync would immediately re-apply Git.
4. Disable auto-sync, then roll back:
   ```bash
   argocd app set podinfo-helm --sync-policy none
   argocd app rollback podinfo-helm <ID>
   ```
   The page shows 6.7.0 again. But `aget podinfo-helm` says **OutOfSync**: the cluster now disagrees with Git, which still says 6.7.1.
5. Re-enable auto-sync and watch your rollback get undone:
   ```bash
   argocd app set podinfo-helm --sync-policy automated
   ```
   Back to 6.7.1.

### Way B: `git revert` (the GitOps way)

6. ```bash
   git revert --no-edit HEAD     # or the commit hash from step 1
   git push
   aget podinfo-helm
   ```
   Back on 6.7.0, `Synced`, auto-sync still on, and `git log` records who rolled back and when.

**Why it matters:** Argo CD's rollback is an emergency brake. It's fast, but it makes the cluster disagree with Git, and you must remember to fix Git afterwards. `git revert` keeps Git as the single source of truth and is the method to use by default.

---

## Exercise 7: A bad deploy

**App:** `podinfo-dev`

1. In `$S/kustomize/overlays/dev/kustomization.yaml`, set `newTag: "9.9.9-does-not-exist"`. Commit and push.
2. Watch:
   ```bash
   aget podinfo-dev
   kubectl -n gitops-dev get pods
   ```
   **You should see:** `Synced` but **`Progressing`**. A new pod is stuck in `ImagePullBackOff`. The *old* pod keeps running, so the page still works: a rolling update never removes old pods until new ones are Ready. After 10 minutes (`progressDeadlineSeconds`) the health becomes **`Degraded`**.
3. Find the cause without leaving Argo CD: in the UI, click the failing pod → **Events**. Or:
   ```bash
   kubectl -n gitops-dev get events --sort-by=.lastTimestamp | tail
   ```
4. Recover:
   ```bash
   git revert --no-edit HEAD && git push
   aget podinfo-dev
   ```

**Why it matters:** `Synced` does not mean "working". Always watch **health** too. In step 4 you'll alert on `Degraded`.

---

## Exercise 8: Promote dev to prod

**App:** `podinfo-prod` (manual)

1. First sync of prod, if you haven't yet:
   ```bash
   argocd app sync podinfo-prod && argocd app wait podinfo-prod --health
   ./$S/scripts/open-app.sh prod      # http://localhost:8084, 3 pods, version 6.7.0
   ```
2. Promote: in `$S/kustomize/overlays/prod/kustomization.yaml` set `newTag: "6.7.1"` (the version dev has been running), and change the prod message. Commit and push.
   > At work, this commit would be a pull request that someone approves. That approval *is* your change management.
3. Review before applying:
   ```bash
   aget podinfo-prod
   argocd app diff podinfo-prod
   ```
   Notice the diff shows a **new ConfigMap name** (`podinfo-config-<new-hash>`) and the Deployment pointing at it. That hash is what makes config changes roll the pods (compare with Exercise 2).
4. Apply it:
   ```bash
   argocd app sync podinfo-prod
   kubectl -n gitops-prod rollout status deploy/podinfo
   ```
   The old `podinfo-config-<old-hash>` ConfigMap is still there (prune is off for prod). Clean it with `argocd app sync podinfo-prod --prune` once you're happy.

**Why it matters:** environments are folders, promotion is a commit, and prod waits for a person. Step 3 automates this pattern across many apps with ApplicationSets.

---

## Exercise 9 (bonus): Ignore expected differences

Sometimes something *else* is meant to change a field. A HorizontalPodAutoscaler changing `replicas` is the classic case, and self-heal would fight it.

1. Simulate the autoscaler: `kubectl -n gitops-dev scale deploy/podinfo --replicas=4`. Self-heal reverts it (Exercise 4).
2. Tell Argo CD to ignore `replicas` on that Deployment. Edit `$S/argocd-apps/03-kustomize-dev.yaml` and add under `spec:`:
   ```yaml
   ignoreDifferences:
     - group: apps
       kind: Deployment
       name: podinfo
       jsonPointers:
         - /spec/replicas
   ```
   and add `- RespectIgnoreDifferences=true` under `syncOptions:`. Then:
   ```bash
   kubectl apply -f $S/argocd-apps/03-kustomize-dev.yaml
   kubectl -n gitops-dev scale deploy/podinfo --replicas=4
   aget podinfo-dev
   ```
   **You should see:** 4 pods stay, and the app stays `Synced`.
3. Undo it (remove the lines, `kubectl apply` again) so later exercises behave as written.

**Why it matters:** you'll meet this with HPAs, webhooks that inject fields, and operators that write to resources you also manage.

---

## Check yourself

Answer without looking back, then check against the README's mental-model table.

1. An app is `Synced` and `Degraded`. What does that tell you?
2. Auto-sync is on but self-heal is off. Someone runs `kubectl scale`. What happens, and when does it get fixed?
3. Why is prune off by default?
4. You need to roll back prod right now and auto-sync is on. What are your two options, and which leaves Git and the cluster agreeing?
5. Why does changing a ConfigMap in `manifests/plain` not change the page, while the same change in the Kustomize overlay does?

<details>
<summary>Answers</summary>

1. The cluster matches Git, but the app isn't working: Git itself contains the problem (bad image, bad config).
2. The app goes `OutOfSync` and stays that way. It's corrected at the next sync, which only happens when a new commit lands or someone syncs manually.
3. Deleting is destructive and hard to undo. A mistaken commit (moved or deleted file) shouldn't silently delete live resources.
4. (a) Disable auto-sync and use `argocd app rollback`; fast, but the cluster now disagrees with Git until you fix Git. (b) `git revert` and push; auto-sync applies it, and Git stays the source of truth. Prefer (b).
5. Pods read env vars at start-up. Plain YAML changes the ConfigMap in place, so nothing restarts. `configMapGenerator` gives the ConfigMap a new hashed name, which changes the Deployment's pod template and triggers a rollout.

</details>
