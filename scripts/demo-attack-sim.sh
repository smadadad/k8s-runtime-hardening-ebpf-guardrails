#!/usr/bin/env bash
set -euo pipefail

[[ $(kubectl config current-context) == kind-hardening-lab ]] || exit 1
ns=tenant-a
image=ghcr.io/smadadad/demo-api:1.0.0
failures=0

expect_denial() {
  local output
  if output=$(kubectl -n "$ns" run "$@" --dry-run=server 2>&1) ||
     ! grep -Fq 'violates PodSecurity' <<<"$output"; then
    failures=1
  fi
  echo "$output"
}

echo 'PSA: privileged container'
expect_denial bad-priv --image="$image" \
  --overrides='{"spec":{"containers":[{"name":"bad-priv","image":"ghcr.io/smadadad/demo-api:1.0.0","securityContext":{"privileged":true}}]}}'

echo 'PSA: root container with :latest'
expect_denial bad-root --image=nginx:latest \
  --overrides='{"spec":{"securityContext":{"runAsUser":0}}}'

# tenant-a would supply the missing limits through its LimitRange.
probe=$(kubectl create -f - -o jsonpath='{.metadata.name}' <<'EOF'
apiVersion: v1
kind: Namespace
metadata:
  generateName: admission-check-
  labels:
    tenant: tenant-a
    pod-security.kubernetes.io/enforce: restricted
EOF
)
trap 'kubectl delete namespace "$probe" --wait=false' EXIT
python3 - "$ns" "$probe" <<'PY'
import copy
import json
import re
import subprocess
import sys

source, namespace = sys.argv[1:]
template = json.loads(subprocess.check_output([
    "kubectl", "-n", source, "get", "deployment/demo-api", "-o", "json"
]))["spec"]["template"]["spec"]
template.pop("serviceAccountName", None)
template.pop("serviceAccount", None)

def check(rule=None):
    spec = copy.deepcopy(template)
    container = spec["containers"][0]
    security = container["securityContext"]
    if rule == "approved-registries":
        container["image"] = "registry.invalid/demo-api:1.0.0"
    elif rule == "disallow-latest-tag":
        container["image"] = "ghcr.io/smadadad/demo-api:latest"
    elif rule == "require-cpu-memory-limits":
        del container["resources"]["limits"]
    elif rule == "read-only-root-filesystem":
        security["readOnlyRootFilesystem"] = False
    elif rule == "run-as-non-root":
        # PSA accepts the pod-level setting. Kyverno requires it per container.
        del security["runAsNonRoot"]
    pod = {"apiVersion": "v1", "kind": "Pod", "spec": spec,
           "metadata": {"name": rule or "baseline", "namespace": namespace}}
    print("Kyverno: expected", "denial by " + rule if rule else "admission", flush=True)
    result = subprocess.run(["kubectl", "create", "--dry-run=server", "-f", "-"],
                            input=json.dumps(pod), text=True, capture_output=True)
    print(result.stdout + result.stderr)
    if not rule:
        return result.returncode == 0
    rules = re.findall(r"^  ([a-z0-9-]+):", result.stderr, re.MULTILINE)
    return (result.returncode != 0 and "kyverno.svc" in result.stderr
            and "denied the request" in result.stderr and rules == [rule])

checks = [None, "approved-registries", "disallow-latest-tag",
          "require-cpu-memory-limits", "read-only-root-filesystem", "run-as-non-root"]
sys.exit(0 if all([check(rule) for rule in checks]) else 1)
PY
kubectl delete namespace "$probe" --wait=false
trap - EXIT

echo 'Tetragon: shell execution'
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

echo 'Cilium: external TCP connection'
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
