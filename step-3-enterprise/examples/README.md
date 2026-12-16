# Examples (not synced)

Nothing in this folder is picked up by the root app. These are patterns you will
meet at work; copy one into `argocd/` (or apply it by hand) when you want to try it.

| File | Pattern |
|---|---|
| `external-secrets/` | External Secrets Operator: secrets live in a vault, Git holds only a pointer |
| `multi-cluster-appset.yaml` | One ApplicationSet deploying to every cluster labelled `env=...` |
| `lock-default-project.yaml` | Empty the `default` project so every app must pick a real project |
