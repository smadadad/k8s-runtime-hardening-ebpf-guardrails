#!/usr/bin/env bash
set -euo pipefail

CLUSTER="${CLUSTER:-hardening-lab}"

cat <<EOF | kind create cluster --name "$CLUSTER" --image kindest/node:v1.32.2 --config -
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
helm repo update cilium kyverno >/dev/null

helm upgrade --install cilium cilium/cilium --version 1.17.6 -n kube-system --wait
helm upgrade --install tetragon cilium/tetragon --version 1.4.1 -n kube-system --wait
helm upgrade --install kyverno kyverno/kyverno --version 3.4.4 -n kyverno --create-namespace --wait

kubectl create namespace tenant-a --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace tenant-a tenant=tenant-a --overwrite

kubectl apply -k "overlays/${PROFILE:-lab}"
echo "Policies applied. Load the demo image and apply base/tenants/tenant-a.yaml."
