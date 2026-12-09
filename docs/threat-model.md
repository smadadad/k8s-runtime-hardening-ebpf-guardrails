# Threat model

Scenario: an attacker gains code execution inside a tenant container (for
example via a vulnerable dependency) and tries to run a cryptominer, steal
credentials, or move laterally.

| Stage | Attacker goal | Control | Layer |
|---|---|---|---|
| Deploy | Run a privileged/root container | Kyverno `pod-hardening`, Gatekeeper `K8sDenyPrivileged`, PSA `restricted` | Admission |
| Deploy | Pull untrusted image | Kyverno `image-supply-chain` | Admission |
| Execute | Escalate privileges | non-root, `allowPrivilegeEscalation: false`, drop ALL caps, seccomp RuntimeDefault | Pod spec |
| Execute | Drop binaries to disk | `readOnlyRootFilesystem`, small `emptyDir` for `/tmp` | Pod spec |
| Execute | Burn CPU/memory | cgroup limits, ResourceQuota, LimitRange | Kubernetes/cgroups |
| Network | Reach mining pool / C2 | Cilium default-deny egress | Network |
| Network | Move laterally | Cilium allow-list ingress per workload | Network |
| Runtime | Spawn shell, read secrets, connect to pool | Tetragon TracingPolicies (observe first, then enforce) | eBPF |

## Honest limits

- Policies here are a lab baseline, not a substitute for patching, image
  scanning, and secrets management.
- Tetragon policies ship in observe mode. Enforce (`Sigkill`) only after
  you have baselined legitimate behaviour.
- Container escapes via kernel bugs are out of scope; use sandboxed
  runtimes (gVisor/Kata) for hostile multi-tenancy.
