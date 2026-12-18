# Audit-first rollout

Install the chart versions in [kind-up.sh](../scripts/kind-up.sh) on a
compatible cluster. Review the [Kyverno HA values](../overlays/prod-reference/helm-values/kyverno-values.yaml)
before using them. Check replica placement, webhook availability, namespace
exclusions and who may create exceptions. The kind run used chart defaults.

## Compare Enforce and Audit on kind

Start from the running README lab. Copy the demo Pod spec and change only
the read-only root setting. This keeps the probe compatible with restricted
Pod Security Admission. The example uses jq.

```bash
kubectl -n tenant-a get deploy demo-api -o json | jq '
  {apiVersion:"v1", kind:"Pod", metadata:{name:"audit-example",namespace:"tenant-a"},
   spec:.spec.template.spec} |
  .spec.containers[0].securityContext.readOnlyRootFilesystem=false
' > /tmp/audit-example.json
kubectl create --dry-run=server -f /tmp/audit-example.json
kubectl apply -k overlays/prod-reference
kubectl get clusterpolicy
kubectl create -f /tmp/audit-example.json
kubectl get policyreport -A
kubectl get policyreport -n tenant-a -o yaml
```

Allow time for reconciliation. Match the report by resource name and check
the failing rule. Delete the probe with `kubectl -n tenant-a delete pod audit-example`.
Audit changes only Kyverno. Cilium and Pod Security Admission remain active.

## Promotion and rollback

Fix failing workloads or document narrowly scoped exceptions. In a separate
overlay, target one ClusterPolicy at a time and set
`spec.validationFailureAction` to `Enforce`. Watch admission errors and
deployment rollouts. Reapply the unchanged prod-reference overlay to return
to Audit. Check per-rule `failureAction` support before upgrading Kyverno.

Stream events from the Tetragon agent on each relevant node with
`kubectl -n kube-system exec POD -c tetragon -- tetra getevents -o compact`.
The supplied actions are `Post`. Only after reviewing legitimate traffic
should you consider the [Sigkill patch](../overlays/prod-reference/patches/tetragon-sigkill.yaml).
Target only the TracingPolicy named `detect-miner-pool-connections`.
A false positive would terminate a real process.

## Lab validation

2026-12-18, kind v0.31.0, Kubernetes v1.32.2, WSL2 kernel
6.6.87.2-microsoft-standard-WSL2. Chart versions were Cilium 1.17.6,
Tetragon 1.4.1 and Kyverno 3.4.4. Both agents listed all three policies
as enabled. Selected output follows, with long lines shortened.

```text
1. Privileged container
Error from server (Forbidden): pods "bad-priv" is forbidden: violates PodSecurity "restricted:latest": privileged
2. Root container with :latest
Error from server (Forbidden): pods "bad-root" is forbidden: violates PodSecurity "restricted:latest"
runAsUser=0 (pod must not set runAsUser=0)
3. Shell execution
deployment "demo-api" successfully rolled out
uid=10001(app) gid=10001(app) groups=10001(app)
process tenant-a/demo-api-d9fc47fcd-9t6hj /bin/sh -c id
4. External TCP connection
TCP 1.1.1.1:443 timed out
```

The worker's `cilium-dbg monitor -t drop` showed the repeated probe.

```text
xx drop (Policy denied) flow 0x67bf3b3d to endpoint 0, ifindex 27, file bpf_lxc.c:1364, , identity 4577->world: 10.0.0.186:43546 -> 1.1.1.1:443 tcp SYN
```

Kyverno Enforce, server dry run

```text
resource Pod/tenant-a/audit-example was blocked due to the following policies

pod-hardening:
  read-only-root-filesystem: 'validation error: readOnlyRootFilesystem must be true;
```

After applying prod-reference, selected output from creation, pod status,
`kubectl get policyreport -A` and the report results

```text
pod/audit-example created
audit-example              1/1     Running   0          24s

NAMESPACE  NAME                                   KIND  NAME           PASS  FAIL  WARN  ERROR  SKIP  AGE
tenant-a   0d99c8b4-6c11-4bf1-887b-bf14ef30066d   Pod   audit-example  8     1     0     0      0     2s

policy : pod-hardening
rule   : read-only-root-filesystem
result : fail
```

## Managed clusters

- [ ] Validated on a managed cluster (AKS/EKS): _date, cluster version, notes_
