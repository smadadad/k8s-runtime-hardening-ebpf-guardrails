#!/usr/bin/env bash
# Local lab: kind cluster (no default CNI) + Cilium + Kyverno + Tetragon.
# Chart versions are intentionally unpinned here; pin them in your own fork.
set -euo pipefail

CLUSTER="${CLUSTER:-hardening-lab}"
# PROFILE=lab (Enforce, default) or prod-reference (Audit). Use lab on kind.

cat <<EOF | kind create cluster --name "$CLUSTER" --config -
kind: Cluster
apiVersion: kind.x-k8s.io/v1alpha4
networking:
  disableDefaultCNI: true
nodes:
  - role: control-plane
  - role: worker
EOF

helm repo add cilium https://helm.cilium.io >/dev/null
helm repo add kyverno https://kyverno.github.io/kyverno >/dev/null
helm repo update >/dev/null

helm upgrade --install cilium cilium/cilium -n kube-system --wait
helm upgrade --install tetragon cilium/tetragon -n kube-system --wait
helm upgrade --install kyverno kyverno/kyverno -n kyverno --create-namespace --wait

kubectl create namespace tenant-a --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace tenant-a tenant=tenant-a --overwrite

kubectl apply -k "overlays/${PROFILE:-lab}"
echo "Lab ready. Try: scripts/demo-attack-sim.sh"
