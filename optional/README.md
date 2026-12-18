# Optional Cosign verification

Neither overlay includes this policy. Use a registry that Kyverno can read.
Sign a published image by digest with your own Cosign key.

```sh
cosign sign --key /secure/cosign.key "$IMAGE_DIGEST_REF"
cosign verify --key cosign.pub "$IMAGE_DIGEST_REF"
```

Set `IMAGE_DIGEST_REF` to the full repository and `@sha256:...` digest.
Replace the placeholder in [the policy](verify-signatures.yaml) with the
indented contents of `cosign.pub`. Keep private keys outside the repository.
Align the registry pattern with the admission allowlist.

Run `kubectl apply -f optional/verify-signatures.yaml`. Deploy signed and
unsigned digest references in a tenant namespace and inspect
`kubectl get policyreport -A -o yaml` for `verify-cosign` before switching
to Enforce. Digest mutation is disabled. The local kind image has no
published signature.
