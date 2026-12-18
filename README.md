# k8s-runtime-hardening-ebpf-guardrails

Layered, multi-tenant Kubernetes security: **admission policy → pod hardening → zero-trust networking → eBPF runtime detection**, with a **lab** profile for testing and a **prod-reference** profile for a safe Audit-first rollout.

**Adams Animashaun** · Dublin, Ireland · [LinkedIn](https://www.linkedin.com/in/adams-animashaun-743011210/) · [GitHub](https://github.com/smadadad)

> **Scope note:** the lab profile is meant to run on kind. The prod-reference profile has **not** yet been validated on a production cluster (see [`docs/rollout-guide.md`](docs/rollout-guide.md)). No performance or incident metrics are claimed for this repo.

## Origin

A cryptominer compromised production containers on a FinTech platform I worked on. The incident ran on Docker Compose on a VPS, not Kubernetes. The app was Next.js running as **root**; the most likely entry was a remote code execution bug (not proven), and the miner arrived through a base64 payload piped into `sh`. The damage was bad because the process could write anywhere, kept every capability, and had no resource ceiling.

The remediation was container hardening: non-root user, `cap_drop: ALL`, `no-new-privileges`, read-only filesystem with `noexec` tmpfs, and CPU/memory limits. This repo is how I would enforce the same lessons on Kubernetes so they depend on policy, not on someone remembering. Full timeline, investigation and the Compose-to-Kubernetes mapping: [`docs/origin-incident.md`](docs/origin-incident.md).

## Layers

| Layer | Tooling | Location |
|---|---|---|
| Admission | Kyverno (primary), OPA Gatekeeper (comparison) | `base/kyverno`, `base/gatekeeper` |
| Pod security | Pod Security Admission `restricted`, securityContext, quotas | `base/tenants` |
| Network | Cilium `CiliumNetworkPolicy` default-deny + allow-lists | `base/cilium` |
| Runtime | Tetragon `TracingPolicy` (miner-pool connects, secret reads, shells) | `base/tetragon` |
| Image | Multi-stage, non-root, numeric-UID Dockerfile | `app/` |

## Profiles

The same rules, applied differently, via Kustomize overlays (not branches, so nothing drifts):

| | `overlays/lab` | `overlays/prod-reference` |
|---|---|---|
| Kyverno mode | Enforce (demo shows denials) | **Audit** first, flip to Enforce per policy |
| Tetragon | observe | observe, with an opt-in `Sigkill` patch after baselining |
| Kyverno install | defaults | 3 admission replicas, system namespaces excluded, policy exceptions on |
| Intended for | throwaway kind cluster | managed cluster, after a documented rollout |

```bash
kubectl apply -k overlays/lab               # lab
kubectl apply -k overlays/prod-reference    # Audit-first
```

## Structure

```
.
├── app/                      # demo workload + hardened Dockerfile
├── base/
│   ├── kyverno/              # pod-hardening, image-supply-chain
│   ├── gatekeeper/           # ConstraintTemplate + Constraint (comparison only)
│   ├── cilium/               # default-deny, DNS, frontend→api allow-list
│   ├── tetragon/             # eBPF tracing policies (observe mode)
│   ├── tenants/              # namespace (PSA), quota, limits, hardened Deployment
│   └── kustomization.yaml
├── overlays/
│   ├── lab/
│   └── prod-reference/       # Audit mode, Sigkill patch, Kyverno Helm values
├── scripts/                  # kind-up.sh, demo-attack-sim.sh
├── tests/                    # Kyverno CLI test cases
├── docs/                     # origin-incident, rollout-guide, threat-model
└── .github/workflows/ci.yml
```

## Quick start (lab)

Prerequisites: `docker`, `kind`, `kubectl`, `helm`.

```bash
make build      # build the hardened demo image
make lab-up     # kind + Cilium + Tetragon + Kyverno, apply overlays/lab
kubectl apply -f base/tenants/tenant-a.yaml
bash scripts/demo-attack-sim.sh
make lab-down
```

You may need to load the image into kind (`kind load docker-image ... --name hardening-lab`) or push it to your registry. The image path `ghcr.io/smadadad/demo-api` and the approved-registry rule are placeholders; change them to your registry.

## What the demo shows

1. A privileged pod is rejected at admission.
2. A root / `:latest` pod from an unapproved registry is rejected.
3. A shell opened in a running pod appears in Tetragon's event stream.
4. Egress to the internet from a tenant pod is blocked by default-deny.

## Verification

- `kustomize build` succeeds for both overlays; the lab profile renders `Enforce` and prod-reference renders `Audit`; the opt-in Sigkill patch changes only the mining-pool policy.
- `kyverno test tests/` passes (privileged and host-namespace rules).
- Not yet done: applying everything to a live cluster. CRD schemas for Cilium, Tetragon and Kyverno change between releases, so validate against the versions you pin.

## Builds on

This repo does not replace the upstream libraries. It combines them around one incident and adds a runnable demo and a rollout path. For broader rule coverage, see:

- [Kyverno policy library](https://github.com/kyverno/policies)
- [Giant Swarm Kyverno policies](https://github.com/giantswarm/kyverno-policies)
- [OPA Gatekeeper library](https://open-policy-agent.github.io/gatekeeper-library/website)
- [Tetragon](https://github.com/cilium/tetragon) and its policy library

## CI

GitHub Actions runs yamllint, hadolint, `kustomize build` for both overlays, kubeconform (core manifests), Kyverno CLI policy tests, and a Trivy config scan.

## Known gaps

- Kubernetes has no `noexec` option on `emptyDir`; the read-only root filesystem, dropped capabilities and Tetragon detection cover that gap.
- Patching the application (here, Next.js) is separate from this repo; hardening limits the damage of an RCE, it does not remove the bug.
- Planned: Kyverno image-signature verification (cosign) and more test cases per rule.
