# ADR-0013: Independent consumer verification workflow and trust policy

- Status: Accepted
- Date: 2026-12-15

## Context

ADR-0006 requires two separate trust levels: an in-run smoke check and an
independent consumer verification path. ADR-0012 implemented the in-run
`verify` stage but left consumers without a reusable way to verify a released
image against their own trust policy. Verification inside the build identity
cannot prove what an independent consumer should trust.

Consumers need to pin the expected source repository, ref, commit, event,
builder commit, and image digest. A release workflow may verify immediately
after publication, while a later audit or incident check may verify a historical
release with the same workflow.

## Decision

Add a reusable, read-only consumer verification workflow
(`.github/workflows/consumer-verify.yml`) backed by the existing
`scripts/verify.sh` in consumer mode.

- Require `image_ref` and `image_digest`; accept an optional `image_tag` that
  must resolve to the same digest. Reject `latest`, `sha-*`, invalid OCI tags,
  and tags that point at a different digest.
- Accept explicit expected source repository, ref, commit, and event, plus the
  expected ci-gates builder commit. Defaults use the caller repository/ref/SHA/
  event and the verification workflow's own commit so a release workflow can
  verify immediately; historical verification must pass the pinned values from
  a committed release record, not from dispatch inputs.
- Pin the Fulcio certificate identity to the ci-gates `attest.yml` workflow path
  and the GitHub OIDC issuer. Pin the source repository/ref/commit/event through
  the certificate claims. After that cryptographic check, require the SLSA v0.2
  statement's subject digest, exact builder commit, build type, source URI and
  commit, and image parameter to match.
- Check out the pinned ci-gates repository and install tools from its committed
  manifest and lockfile. The workflow does not use the caller's `bin/mise`,
  lockfile, or tasks, so a producer-controlled toolchain cannot make same-repo
  verification tautological.
- Grant only `contents: read` and `packages: read`. The job receives no
  `id-token`, no registry write permission, no consumer secrets, and runs no
  consumer tasks. It uploads a sanitized `consumer-verify-results` artifact.
- Keep the in-run `verify` stage unchanged as a smoke check. The consumer
  workflow is the documented real trust path.

Consumers own their policy invocation: they pin this workflow to the protected
`@v1` tag or a full ci-gates SHA and pass the source, builder, and digest they
expect. For same-run publication checks, the builder commit defaults to the
verification workflow's commit; for later verification, the builder commit must
be recorded and pinned explicitly.

## Rationale

Reusing the verification script keeps the cryptographic checks identical while
making the expected claims explicit. Pinning the certificate identity and the
source claims is the cryptographic proof; provenance fields such as `builder.id`
are claims checked afterwards against an exact platform commit. Requiring the
digest and optionally checking the release tag prevents verifying a mutable tag
as if it were the released artifact.

## Consequences

- The calling job must grant `contents: read` and `packages: read`; private GHCR
  packages also require the consumer workflow token to have package read access.
- The workflow does not use OIDC or write to the registry, so it is safe to run
  after publication, on a schedule, or during an incident review.
- Defaults are only valid when verifying the artifact built from the current
  caller ref and commit. Historical verification requires explicit source and
  builder values from a reviewed, committed release record.
- The caller must grant `contents: read` for the ci-gates checkout. The workflow
  does not need the consumer repository checked out.
- Verification still cannot prove the build was hermetic or that every build
  input was attested. It proves the digest was signed by the expected workflow
  identity and that the signed provenance matches the pinned source and builder.
- Live Sigstore/Fulcio/Rekor reads and GHCR signature access remain release E2E
  validation; unit tests use faked tools.
