#!/usr/bin/env bash
# Practice incidents from RUNBOOK.md on purpose.
#   ./drill.sh drift <env>       change replicas by hand; self-heal should undo it
#   ./drill.sh errors <env>      make demo-app return 50% errors (through Git is the
#                                real way; this patches live to show self-heal + alerts)
#   ./drill.sh traffic <env>     send requests so the error-rate alert has data
#   ./drill.sh bad-image <env>   point the env at a tag that does not exist (in Git)
set -euo pipefail
cmd="${1:-}"; env="${2:-dev}"; ns="demo-$env"
HERE="$(cd "$(dirname "$0")/.." && pwd)"

case "$cmd" in
  drift)
    kubectl -n "$ns" scale deploy/demo-app --replicas=5
    echo "Scaled to 5. Watch Argo CD put it back:  kubectl -n $ns get deploy demo-app -w"
    ;;
  errors)
    # Pause self-heal so the live change sticks long enough to fire the alert
    argocd app set "demo-$env" --self-heal=false || true
    kubectl -n "$ns" set env deploy/demo-app FAIL_RATE=0.5
    echo "FAIL_RATE=0.5 set live and self-heal paused. Run: $0 traffic $env"
    echo "When done: argocd app set demo-$env --self-heal && argocd app sync demo-$env"
    ;;
  traffic)
    echo "Sending 1 request/0.2s to http://demo-$env.localhost:8080 (Ctrl-C to stop)"
    while true; do curl -s -o /dev/null -w "%{http_code} " "http://demo-$env.localhost:8080/"; sleep 0.2; done
    ;;
  bad-image)
    f="$HERE/deploy/overlays/$env/kustomization.yaml"
    yq -i '.images[0].newTag = "9.9.9-does-not-exist"' "$f"
    git add "$f" && git commit -m "drill($env): bad image tag" && git push
    echo "Pushed a bad tag. Pods go ImagePullBackOff; follow RUNBOOK.md section 4 to roll back."
    ;;
  *) sed -n '2,8p' "$0"; exit 1;;
esac
