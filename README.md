# Kubernetes runtime hardening lab

A compromised web process can consume a node, write tools to disk and
contact a mining pool. This lab combines admission checks, container
restrictions, network policy and eBPF events. On a two-node kind cluster,
admission rejected both unsafe pods, Tetragon recorded a shell and Cilium
dropped an outbound connection. Switching Kyverno to Audit let a pod run
while reporting its writable root filesystem.

## Origin

A cryptominer ran inside a Docker Compose deployment on a single VPS.
A Next.js remote code execution flaw was the most likely entry point,
but the logs could not prove it. Running as root with writable storage and
no resource ceiling amplified the damage. [Incident investigation](docs/origin-incident.md)

## Four layers

```mermaid
flowchart LR
  A["1. Admission<br/>Kyverno + Pod Security"] -->|admitted| B["2. Workload<br/>UID 10001 + cgroups"]
  B -->|traffic| C["3. Network<br/>Cilium"]
  B -. kernel events .-> D["4. Detection<br/>Tetragon"]
```

| Threat | Control |
|---|---|
| Privileged pods, host namespaces, unapproved images | Kyverno rules and restricted Pod Security Admission |
| Privilege escalation, file writes, resource exhaustion | Drop ALL capabilities, disable escalation, read-only root, CPU and memory limits |
| Lateral movement and mining traffic | Default deny with DNS egress and same-namespace frontend ingress to TCP 8080 |
| Shells, sensitive file reads, selected pool ports | Tetragon records matching events with `Post` |

## Quick start

Use a disposable Linux or WSL2 environment with Docker access, Bash, GNU
coreutils and the CLI versions below. The lab installs a CNI and cluster-wide
policies. Use a fresh kubeconfig and keep the same shell throughout.

```bash
export KUBECONFIG="$PWD/.lab-kubeconfig"
make build
make lab-up
kind load docker-image ghcr.io/smadadad/demo-api:1.0.0 --name hardening-lab
kubectl apply -f base/tenants/tenant-a.yaml
bash scripts/demo-attack-sim.sh
```

Expect two server-side denials, UID 10001, a shell event and a TCP timeout.
The [run log](docs/rollout-guide.md#lab-validation) includes a separate
Cilium drop trace. A timeout alone cannot identify the cause.

## Profiles

`overlays/lab` inherits Enforce. For a rollout, start with
`kubectl apply -k overlays/prod-reference`, review `kubectl get policyreport -A`
and promote one policy at a time. Only Kyverno switches to Audit.
Follow the [rollout guide](docs/rollout-guide.md) before teardown.
Run `make lab-down` to remove the lab.

## Verified

On 2026-12-18 the kind run used Docker Desktop 4.55.0 (Engine 29.1.3),
kind 0.31.0, Kubernetes 1.32.2, kubectl 1.35.0, Helm 3.17.3,
Make 4.3 and Git 2.43.0. WSL2 used Docker Desktop's Windows Docker and
kind clients. Charts were Cilium 1.17.6, Tetragon 1.4.1 and Kyverno
3.4.4 (app 1.14.4). Both nodes loaded all three tracing policies.
The [Audit example](docs/rollout-guide.md#lab-validation) reported one failure.

`make lint test scan` built both overlays with Kustomize 5.7.1, ran
yamllint 1.37.1 and hadolint 2.12.0, checked five resources with
kubeconform 0.6.7 and passed 18 Kyverno CLI 1.14.4 assertions.
Trivy 0.77.0 found five HIGH/CRITICAL issues in `tests/resources.yaml`.
The CI scan excludes only that fixture file. The optional Cosign manifest
passed a server-side dry run.

## Not yet verified

AKS/EKS, the HA values, Gatekeeper, signed image admission, Sigkill,
DNS and frontend allow paths, and triggering each custom kprobe remain
open. The shell event demonstrates process visibility. It does not
establish which custom selector fired.

## Limits and upstream projects

Writable `emptyDir` still allows execution. DNS remains available and
port matching misses traffic on other ports. Registry and tag checks
cannot establish provenance. See the [threat model](docs/threat-model.md)
and [optional Cosign setup](optional/README.md).

Built on [Kyverno](https://kyverno.io/policies/),
[Cilium](https://docs.cilium.io/en/stable/security/policy/layer3/),
[Tetragon](https://tetragon.io/docs/) and [kind](https://kind.sigs.k8s.io/).
The [Gatekeeper example](base/gatekeeper/deny-privileged.yaml) is a separate
alternative based on the [Gatekeeper library](https://github.com/open-policy-agent/gatekeeper-library).
