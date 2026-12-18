# Origin: the incident behind this repo

This repo exists because of a real cryptominer compromise on a production
FinTech platform. The incident ran on **Docker Compose on a single VPS, not
Kubernetes**. This repo is how the same lessons would be enforced on a
cluster. Nothing here claims the controls were run in production on Kubernetes.

## What was seen

- The admin frontend became unresponsive after what looked like an ordinary
  container crash.
- `docker stats` showed one container at ~420% CPU with 13,000+ PIDs.
- Application logs showed repeated execution of `echo <base64> | base64 -d | sh`.
- `docker top` / `docker exec ps aux` showed unknown randomly named binaries
  as children of the Next.js process.

## How it was investigated (layer by layer)

| Layer | Check | Finding |
|---|---|---|
| Application | container logs | base64 payload piped to `sh`, with a timestamp |
| Container | `docker stats`, `docker top` | runaway CPU, thousands of PIDs, unknown binaries |
| Host | `ps`, crontabs, systemd timers | host itself looked clean |
| cgroup/runtime | `/proc/<pid>/cgroup`, `/proc/<pid>/exe` | every malicious process was inside the container's cgroup |
| Image/config | image history, mounts, privileges, Docker socket | no host mounts, not privileged, socket not exposed; app ran as **root** on Next.js 16.0.3 |

Hypotheses were ranked before acting: (1) runtime RCE in the app running as
root, (2) poisoned image or CI build, (3) host compromise or exposed Docker
API. The cgroup and socket checks made (3) unlikely; two images with
different build dates made (2) less likely than (1).

## What was done

1. Stopped the infected containers **without deleting anything**, to contain
   the damage and keep evidence.
2. Exported filesystems and logs, and decoded the base64 payload: a miner
   dropper that fetched a binary from a remote host, started mining against a
   public pool, and set up cron and `systemd-run` persistence.
3. Removed the infected containers, tagged the bad images so they could not be
   reused, rebuilt with a hardened Dockerfile, and redeployed.
4. Verified only the expected `node` process ran, as UID 1001, with CPU and
   PID counts back to normal, and re-checked the host for leftover miners.

## What is and is not known

- **Not proven:** the initial entry point. The most likely cause is a remote
  code execution bug in the Next.js app, but the logs from the moment of
  infection were not available to confirm it.
- **Proven:** why it was so damaging. The process ran as root, could write
  anywhere, kept all capabilities, and had no resource ceiling.
- A later build still warned that Next.js 16.0.3 had a known vulnerability,
  so patching the framework is a separate fix this repo does not replace.

## Docker Compose fix → Kubernetes enforcement

| Compose setting used in the fix | What it does | Kubernetes equivalent | Enforced here by |
|---|---|---|---|
| `user: "1001:1001"` / `USER` | non-root process | `runAsNonRoot: true`, `runAsUser` | Kyverno `run-as-non-root`, PSA `restricted` |
| `cap_drop: [ALL]` | removes Linux capabilities | `capabilities.drop: ["ALL"]` | Kyverno `drop-all-capabilities` |
| `no-new-privileges: true` | blocks setuid escalation | `allowPrivilegeEscalation: false` | Kyverno `no-privilege-escalation` |
| `read_only: true` | no writes to root FS | `readOnlyRootFilesystem: true` | Kyverno `read-only-root-filesystem` |
| `tmpfs: /tmp:noexec,nosuid` | writable scratch that cannot run binaries | `emptyDir` at `/tmp` | see note below |
| CPU / memory limits | cgroup ceiling | `resources.limits`, ResourceQuota | Kyverno `require-cpu-memory-limits` |
| (not in Compose) | stop outbound to mining pool | default-deny egress | Cilium policies |
| (not in Compose) | see shells, pool connects | eBPF tracing | Tetragon policies |

Kubernetes has no `noexec` mount option on `emptyDir`.

The read-only root filesystem limits where a process can write. Dropping
capabilities limits privileged operations, and Tetragon can record matching
shell executions. A process can still write and execute a binary in writable
scratch space or pass a script to an interpreter. None of these controls
makes the volume non-executable.
