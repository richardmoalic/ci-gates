# ADR-0011: Keyless attestation and SLSA provenance for container digests

- Status: Accepted
- Date: 2026-12-14

## Context

The pipeline builds and scans an immutable GHCR manifest digest. Consumers and
release promotion need a verifiable claim tying that digest to the source
commit and the platform workflow that produced it. Long-lived signing keys add
custody, rotation, and leakage risk. GitHub Actions can issue short-lived OIDC
tokens, and Sigstore keyless signing binds a Fulcio certificate and Rekor entry
to that workflow identity.

Attestation must also be scoped: signing an unprotected branch or pull-request
commit would create a trusted-looking signature for code that has not passed the
repository's protected-ref controls.

## Decision

Add an independently callable `attest` stage after `scan`:

- Sign only the immutable `image_ref@sha256:<digest>` and only when the ref is
  protected (`github.ref_protected` in the pipeline and `REF_PROTECTED=true` in
  the script).
- Use `cosign` keyless signing with the GitHub Actions OIDC provider
  (`--oidc-provider github-actions`). No long-lived key is stored in the
  repository or consumer configuration.
- Attach SLSA v0.2 provenance with `cosign attest --type slsaprovenance`. The
  predicate identifies the platform workflow commit as the builder, the caller
  repository/ref/commit as the source material, and the immutable image digest
  as the subject (wrapped by cosign). It does not claim complete parameters or
  materials: the image build is not hermetic, base-image inputs are not
  enumerated, and image-build inputs are not all captured by the attest stage.
- Grant the attest job only `contents: read`, `packages: write`, and
  `id-token: write`. It runs no consumer tasks, receives no consumer secrets,
  and removes the platform checkout before signing.
- Authenticate GHCR writes through a temporary `DOCKER_CONFIG` populated by
  `docker login --password-stdin`. Remove `GITHUB_TOKEN` and `GITHUB_ACTOR` from
  the environment before cosign runs; scrub `COSIGN_*`, `SIGSTORE_*`, and
  `TUF_*` configuration inherited from consumer `mise.toml`.
- Write the provenance predicate and a summary to a bounded `attest-results`
  audit artifact. The artifact is not an input to promotion; the registry
  digest and its signatures/attestations are the contract.
- Non-container consumers and unprotected refs skip the stage. No image means
  nothing to sign in v1; non-image artifact attestation is out of scope.

Verification is a separate concern. The in-run `verify` stage may check that the
signature and attestation are readable, but independent consumer verification
against a pinned identity/trust policy remains the real trust path (ADR-0006).
A verification policy must pin the Fulcio certificate identity and issuer (and
the expected source/builder claims); the predicate's `builder.id` is a claim,
not proof of the signing identity.

## Rationale

Keyless signing removes key custody and makes the signing identity the
short-lived workflow identity. Signing by digest prevents mutable-tag races,
and SLSA provenance makes source/builder metadata auditable. Protected-ref
gating keeps signatures out of untrusted PR refs while still allowing
same-repository validation before merge.

## Consequences

- Consumers with images must grant `packages: write` and `id-token: write` to
  the calling job. Non-container consumers continue to need neither.
- Signing depends on GitHub OIDC and the public Sigstore services (Fulcio and
  Rekor). This is a network dependency in release builds; failures are blocking,
  never downgraded to unsigned output.
- The signature/attestation is stored in the OCI registry and is tied to the
  digest. Re-tagging or promotion must not rebuild the image.
- The provenance format and builder identity become part of the verification
  contract. Changes require a migration note and verification coverage.
- The in-run stage cannot by itself prove the image was built from the claimed
  source; it records the platform's claim. Independent verification and build
  policy remain necessary.
