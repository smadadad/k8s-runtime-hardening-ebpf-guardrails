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

### Admission attribution

The first two requests stopped at restricted PSA. The repeat run of
`scripts/demo-attack-sim.sh` used a temporary namespace with restricted PSA
and the tenant label. This avoids the LimitRange in tenant-a, which adds
limits before Kyverno sees a Pod. Server dry runs reached the live webhook
without pulling images. The baseline succeeded. Each change below produced
one rule failure. The last Pod kept the pod-level non-root setting.

```text
pod/baseline created (server dry run)
Error from server: error when creating "STDIN": admission webhook "validate.kyverno.svc-fail" denied the request:

image-supply-chain:
  approved-registries: 'validation error: Images must come from ghcr.io/smadadad/
    (edit this list for your registry). rule approved-registries failed at path /spec/containers/0/image/'

image-supply-chain:
  disallow-latest-tag: 'validation error: Use an explicit version tag or digest, not
    '':latest'' or no tag. rule disallow-latest-tag failed at path /spec/containers/0/image/'

pod-hardening:
  require-cpu-memory-limits: 'validation error: CPU and memory limits are required
    (cgroup containment). rule require-cpu-memory-limits failed at path /spec/containers/0/resources/limits/'

pod-hardening:
  read-only-root-filesystem: 'validation error: readOnlyRootFilesystem must be true;
    mount an emptyDir for scratch space. rule read-only-root-filesystem failed at
    path /spec/containers/0/securityContext/readOnlyRootFilesystem/'

pod-hardening:
  run-as-non-root: 'validation error: Containers must set securityContext.runAsNonRoot=true.
    rule run-as-non-root failed at path /spec/containers/0/securityContext/runAsNonRoot/'
```

### Audit comparison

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
audit-example              1/1     Running   0          22s

NAMESPACE  NAME                                   KIND  NAME           PASS  FAIL  WARN  ERROR  SKIP  AGE
tenant-a   5626207e-d86c-415a-ab20-efe0d612ed0e   Pod   audit-example  8     1     0     0      0     1s

policy : pod-hardening
rule   : read-only-root-filesystem
result : fail
```

### Tetragon events

On 2026-12-18 the worker was running Tetragon 1.4.1. The namespace-filtered
stream showed process starts but missed the kprobes. The worker stream
without that filter showed kprobes with incomplete process metadata.
The PIDs below matched process starts in the same capture. No hook or
selector changes were needed.

```bash
kubectl -n kube-system exec tetragon-fnlht -c tetragon -- tetra getevents -o json
```

The demo pod was `demo-api-d9fc47fcd-dbwjb`. A Python subprocess ran
`/bin/sh -c id` and the parent attempted TCP to the documentation address
192.0.2.1 on port 3333. Opening the real file as UID 10001 failed before
the read hook. The two commands returned these errors.

```text
TimeoutError: timed out
PermissionError: [Errno 13] Permission denied: '/etc/shadow'
```

For a positive read control, a separate `file-check` pod used the demo
security settings and an emptyDir mounted over `/etc`. It wrote and read
the seven bytes `fixture` at `/etc/shadow`. No credential contents were
used. The hook saw MAY_READ (4) and returned 0.

Selected fields from `tetra getevents`, grouped by UTC timestamp and PID

```text
32278 /bin/sh demo-api-d9fc47fcd-dbwjb
2026-12-18T05:11:41.876266591Z {"function_name": "__x64_sys_execve", "args": [{"string_arg": "/bin/sh"}], "action": "KPROBE_ACTION_POST", "policy_name": "detect-shell-in-tenant"}

32272 /usr/local/bin/python demo-api-d9fc47fcd-dbwjb
2026-12-18T05:11:42.287664094Z {"function_name": "tcp_connect", "args": [{"sock_arg": {"family": "AF_INET", "type": "SOCK_STREAM", "protocol": "IPPROTO_TCP", "saddr": "10.0.1.230", "daddr": "192.0.2.1", "sport": 47118, "dport": 3333, "cookie": "18446630404720843264", "state": "TCP_SYN_SENT"}}], "action": "KPROBE_ACTION_POST", "policy_name": "detect-miner-pool-connections"}

32310 /usr/local/bin/python file-check
2026-12-18T05:11:50.451488881Z {"function_name": "security_file_permission", "args": [{"file_arg": {"path": "/etc/shadow", "permission": "-rw-r--r--"}}, {"int_arg": 4}], "action": "KPROBE_ACTION_POST", "policy_name": "detect-sensitive-file-access", "return": {"int_arg": 0}}
```

### Sigkill and rollback

On the disposable lab only, the JSON patch targeted the pool policy.
It applies across the cluster. The probe was a separate exec process.
Reapplying prod-reference restored Post before the repeat connection.

```text
tracingpolicy.cilium.io/detect-miner-pool-connections patched
33817 /usr/local/bin/python demo-api-d9fc47fcd-dbwjb
2026-12-18T05:22:03.678009139Z {"function_name": "tcp_connect", "args": [{"sock_arg": {"family": "AF_INET", "type": "SOCK_STREAM", "protocol": "IPPROTO_TCP", "saddr": "10.0.1.230", "daddr": "192.0.2.1", "sport": 60002, "dport": 3333, "cookie": "18446630402175300864", "state": "TCP_SYN_SENT"}}], "action": "KPROBE_ACTION_SIGKILL", "policy_name": "detect-miner-pool-connections"}
command terminated with exit code 137
kubectl exit=137
tracingpolicy.cilium.io/detect-miner-pool-connections configured
Post
33894 /usr/local/bin/python demo-api-d9fc47fcd-dbwjb
2026-12-18T05:22:15.980822590Z {"function_name": "tcp_connect", "args": [{"sock_arg": {"family": "AF_INET", "type": "SOCK_STREAM", "protocol": "IPPROTO_TCP", "saddr": "10.0.1.230", "daddr": "192.0.2.1", "sport": 35366, "dport": 3333, "cookie": "18446630404152789248", "state": "TCP_SYN_SENT"}}], "action": "KPROBE_ACTION_POST", "policy_name": "detect-miner-pool-connections"}
TimeoutError: timed out
command terminated with exit code 1
restored exit=1
```

## Managed clusters

- [ ] Validated on a managed cluster (AKS/EKS): _date, cluster version, notes_
