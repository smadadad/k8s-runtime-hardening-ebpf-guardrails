# Rollout guide: Audit first, then Enforce

Turning on Enforce cold is how you break legitimate workloads at 2 a.m.
The prod-reference profile therefore starts in **Audit**.

## 1. Install pinned versions

Pin chart versions (Cilium, Tetragon, Kyverno) instead of tracking latest.
Install Kyverno with `overlays/prod-reference/helm-values/kyverno-values.yaml`
(3 admission replicas, system namespaces excluded). Verify the value keys
against the chart version you pin.

## 2. Apply policies in Audit

```bash
kubectl apply -k overlays/prod-reference
```

Nothing is blocked yet; violations are recorded.

## 3. Read the reports

```bash
kubectl get clusterpolicy                      # all should be READY
kubectl get policyreport -A                    # per-namespace results
kubectl get policyreport -n tenant-a -o yaml | grep -B2 -A6 "result: fail"
```

For each failure decide: fix the workload (preferred) or add a documented
Kyverno `PolicyException`. Do not weaken the rule to make the report green.

## 4. Flip to Enforce one policy at a time

Change one policy's `validationFailureAction` to `Enforce`, apply, and watch
deployments for a day before the next. Keep the rollback to one command
(`kubectl apply -k overlays/prod-reference` restores Audit).

## 5. Tetragon: observe, baseline, then enforce

```bash
kubectl -n kube-system exec ds/tetragon -c tetragon -- tetra getevents -o compact
```

Collect events for a representative period. If nothing legitimate triggers a
policy, enable `overlays/prod-reference/patches/tetragon-sigkill.yaml` (see
the commented patch in that overlay's kustomization).

## 6. Failure modes to decide on deliberately

- **Admission webhook down:** with a failing webhook a cluster can refuse new
  pods. HA replicas and excluded system namespaces reduce the risk; choose
  the failure policy knowingly.
- **Kyverno version drift:** newer releases move `validationFailureAction`
  into per-rule `failureAction`. Check release notes when upgrading.
- **Blast radius of Sigkill:** a false positive kills a real process.

## Validation status

The lab profile is meant to be run on kind (`make lab-up`). The
prod-reference profile has **not** been validated on a production cluster.
Record where and when it was validated here once it has been:

- [ ] Validated on a managed cluster (AKS/EKS): _date, cluster version, notes_
