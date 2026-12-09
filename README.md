# k8s-runtime-hardening-ebpf-guardrails

Layered, multi-tenant Kubernetes security: **admission policy → pod hardening → zero-trust networking → eBPF runtime detection**. Built as a reproducible local lab (kind) so every control can be demonstrated and tested.

**Adams Animashaun** · Dublin, Ireland · [LinkedIn](https://www.linkedin.com/in/adams-animashaun-743011210/) · [GitHub](https://github.com/smadadad)

> **Scope note:** this is a lab/reference implementation, not a production deployment. No performance or incident metrics are claimed for it.

## Why this exists

The design is informed by hands-on remediation of a cryptominer incident on a FinTech platform, where the lasting fixes were container hardening: non-root execution, dropped capabilities, read-only filesystems, and cgroup resource limits. This repo turns those lessons into policy-as-code so they are enforced by the cluster rather than remembered by people.

## Layers

| Layer | Tooling | Location |
|---|---|---|
| Admission | Kyverno (primary), OPA Gatekeeper (comparison) | `policies/` |
| Pod security | Pod Security Admission `restricted`, securityContext, quotas | `manifests/tenants/` |
| Network | Cilium `CiliumNetworkPolicy` default-deny + allow-lists | `network/cilium/` |
| Runtime | Tetragon `TracingPolicy` (miner-pool connects, secret reads, shells) | `runtime/tetragon/` |
| Image | Multi-stage, non-root, numeric-UID Dockerfile | `app/` |

See [`docs/threat-model.md`](docs/threat-model.md) for the control-to-threat mapping and known limits.

## Structure

```
.
├── app/                  # demo workload + hardened Dockerfile
├── manifests/tenants/    # namespace (PSA), quota, limits, hardened Deployment
├── policies/
│   ├── kyverno/          # pod-hardening, image-supply-chain
│   └── gatekeeper/       # ConstraintTemplate + Constraint (deny privileged)
├── network/cilium/       # default-deny, DNS, frontend→api allow-list
├── runtime/tetragon/     # eBPF tracing policies (observe mode)
├── scripts/              # kind-up.sh, demo-attack-sim.sh
├── tests/                # kyverno CLI test cases
├── docs/threat-model.md
└── .github/workflows/ci.yml
```

## Quick start

Prerequisites: `docker`, `kind`, `kubectl`, `helm`.

```bash
make build      # build the hardened demo image
make lab-up     # kind + Cilium + Tetragon + Kyverno, apply all policies
kubectl apply -f manifests/tenants/tenant-a.yaml
bash scripts/demo-attack-sim.sh
make lab-down
```

You may need to load the image into kind (`kind load docker-image ... --name hardening-lab`) or push it to your registry.

## What the demo shows

1. A privileged pod is rejected at admission.
2. A root / `:latest` pod from an unapproved registry is rejected.
3. A shell opened in a running pod appears in Tetragon's event stream.
4. Egress to the internet from a tenant pod is blocked by default-deny.

## CI

GitHub Actions runs yamllint, hadolint, kubeconform (core manifests), Kyverno CLI policy tests, and a Trivy config scan.

## Status and next steps

- Kyverno policies, Cilium policies, and Tetragon policies are written but should be validated on your cluster versions; CRD schemas change between releases.
- Tetragon runs in observe mode; add `Sigkill` actions after baselining.
- Planned: Kyverno image-signature verification (cosign) and more test cases per rule.
