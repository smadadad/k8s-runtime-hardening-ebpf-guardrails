#!/usr/bin/env bash
# Harmless demonstrations that each control fires. Nothing here mines or
# exfiltrates anything; it only triggers the detections/denials.
set -uo pipefail
NS=tenant-a

echo "== 1. Admission: privileged pod must be DENIED =="
kubectl -n "$NS" run bad-priv --image=ghcr.io/smadadad/demo-api:1.0.0 \
  --overrides='{"spec":{"containers":[{"name":"bad-priv","image":"ghcr.io/smadadad/demo-api:1.0.0","securityContext":{"privileged":true}}]}}' \
  2>&1 | tail -3

echo "== 2. Admission: pod running as root with :latest must be DENIED =="
kubectl -n "$NS" run bad-root --image=nginx:latest 2>&1 | tail -3

echo "== 3. Runtime: shell in a running pod (Tetragon should log execve) =="
POD=$(kubectl -n "$NS" get pod -l app=demo-api -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
[ -n "$POD" ] && kubectl -n "$NS" exec "$POD" -- sh -c 'id' 2>&1 | tail -2
echo "Inspect events: kubectl -n kube-system exec ds/tetragon -c tetragon -- tetra getevents -o compact"

echo "== 4. Network: egress to the internet must be BLOCKED by default-deny =="
[ -n "$POD" ] && kubectl -n "$NS" exec "$POD" -- python -c \
  "import urllib.request;urllib.request.urlopen('http://example.com',timeout=3)" 2>&1 | tail -1
