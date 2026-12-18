#!/usr/bin/env bash
set -euo pipefail

ns=tenant-a
image=ghcr.io/smadadad/demo-api:1.0.0
failures=0

expect_denial() {
  local output
  if output=$(kubectl -n "$ns" run "$@" --dry-run=server 2>&1) ||
     ! grep -Eqi 'denied the request|violates PodSecurity|blocked due to' <<<"$output"; then
    failures=1
  fi
  echo "$output"
}

echo '1. Privileged container'
expect_denial bad-priv --image="$image" \
  --overrides='{"spec":{"containers":[{"name":"bad-priv","image":"ghcr.io/smadadad/demo-api:1.0.0","securityContext":{"privileged":true}}]}}'

echo '2. Root container with :latest'
expect_denial bad-root --image=nginx:latest \
  --overrides='{"spec":{"securityContext":{"runAsUser":0}}}'

echo '3. Shell execution'
kubectl -n "$ns" rollout status deployment/demo-api --timeout=120s
pod=$(kubectl -n "$ns" get pod -l app=demo-api -o jsonpath='{.items[0].metadata.name}')
node=$(kubectl -n "$ns" get pod "$pod" -o jsonpath='{.spec.nodeName}')
agent=$(kubectl -n kube-system get pod -l app.kubernetes.io/name=tetragon \
  --field-selector "spec.nodeName=$node" -o jsonpath='{.items[0].metadata.name}')
events=$(mktemp)
trap 'rm -f "$events"' EXIT
timeout 12 kubectl -n kube-system exec "$agent" -c tetragon -- \
  tetra getevents -o compact --namespace "$ns" >"$events" &
stream=$!
sleep 2
kubectl -n "$ns" exec "$pod" -- /bin/sh -c id
wait "$stream" || [[ $? == 124 ]] || failures=1
grep -F "$pod" "$events" | grep -E '/(da)?sh .*id' || failures=1

echo '4. External TCP connection'
kubectl -n "$ns" exec "$pod" -- python -c '
import socket
try:
    socket.create_connection(("1.1.1.1", 443), timeout=4)
except TimeoutError:
    print("TCP 1.1.1.1:443 timed out")
else:
    raise SystemExit("Unexpected external connection")
' || failures=1
exit "$failures"
