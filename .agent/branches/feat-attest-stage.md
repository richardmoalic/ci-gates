# feat/attest-stage — task list

## Scope

Add the reusable signing and provenance stage after `scan`:

- `attest.yml` signs the immutable `image_ref@image_digest` with keyless
  Sigstore (`cosign`/Fulcio/Rekor) and attaches an SLSA v0.2 provenance
  predicate.
- Signing runs only for container consumers on protected branches/tags
  (`github.ref_protected`). Non-container consumers and unprotected refs skip
  cleanly.
- The attest job receives only `contents: read`, `packages: write`, and
  `id-token: write`; it does not run consumer tasks and receives no consumer
  secrets.
- `scripts/attest.sh` validates the image/digest and source metadata, logs in to
  GHCR with the workflow token on stdin, generates and validates the provenance
  predicate outside the consumer workspace, signs and attests the digest, and
  writes outputs, an auditable summary, and a bounded provenance artifact.
- Pipeline wiring, ADR, actionlint ignores, and
  onboarding/architecture/security/testing/traps/AGENTS updates.

Out of scope: in-run `verify`, immutable `publish`, consumer verification
workflow, multi-image/matrix attestation, non-image artifact attestation, and
real Sigstore/OIDC E2E.

## Decisions

- Use cosign keyless signing with the GitHub Actions OIDC provider; no
  long-lived signing keys and no consumer-supplied Sigstore/Cosign tokens.
- Attach SLSA v0.2 provenance (`slsa-verifier`-oriented) with the platform
  workflow commit as builder, the caller repository/ref/commit as source, and
  the immutable image digest as the signed subject.
- Gate signing on both `github.ref_protected` in the pipeline and
  `REF_PROTECTED=true` in the script. A direct script invocation with
  `REF_PROTECTED=false` fails; the workflow skips unprotected refs without
  granting signing permissions.
- Authenticate registry writes through a temporary `DOCKER_CONFIG` populated by
  `docker login --password-stdin`; remove `GITHUB_TOKEN`/`GITHUB_ACTOR` from the
  environment before cosign runs.
- Scrub `COSIGN_*`/`SIGSTORE_*`/`TUF_*` configuration inherited from consumer
  `mise.toml`, preserving only test overrides.
- Keep the provenance artifact as an audit record, not as a cross-run input.
  Promotion and verification use the registry digest and signatures.

## Tasks

- [x] Add `.agent/decisions/0011-keyless-attestation-and-provenance.md`.
- [x] Add `.github/workflows/attest.yml`.
- [x] Add `scripts/attest.sh`.
- [x] Add `tests/scripts/attest.bats`.
- [x] Wire `attest` into `pipeline.yml` after `scan`, with outputs and
      protected-ref/image conditions.
- [x] Add actionlint ignores for `job.workflow_*` and the new stage reference.
- [x] Update onboarding, architecture, security, testing, technical traps, ADR
      index, and AGENTS.
- [x] Run full tests and static/pin/secret checks.
- [x] Push, open PR, review with `review-muse`, and merge when clean.

## Checks

Passed on 2026-12-14:

- `./bin/mise run test:scripts` — 108/108, including 20 `attest` cases.
- `./bin/mise exec -- bats --print-output-on-failure tests/scripts/attest.bats`
  — 20/20.
- `./bin/mise run lint:actionlint -- .github/workflows/*.yml`.
- `./bin/mise run lint:yamlfmt -- .github docs .agent`.
- `./bin/mise run lint:typos`.
- `./bin/mise exec -- shellcheck scripts/attest.sh`.
- `./bin/mise exec -- shfmt -d scripts/attest.sh tests/scripts/attest.bats`.
- `./bin/mise run pin-lint`.
- `./bin/mise run remote-exec-lint`.
- `./bin/mise lock --check` — 22 tool versions, 88 platform entries.
- `RUN_MANIFEST_OUTPUT=... ./bin/mise run run-manifest`.
- `./bin/mise exec -- bash scripts/commit-lint.sh .`.
- `./bin/mise run secret-scan` — full history clean.
- Staged secret scan after staging the change.

Not exercised: real keyless Sigstore/Fulcio/Rekor signing, OIDC token
issuance, a private GHCR signature/attestation push, or
`slsa-verifier`/`cosign verify-attestation` against the produced predicate.
Those remain release-E2E work.

## Follow-ups

- In-run `verify` (signature + provenance readability) and consumer verification
  guide.
- Immutable digest `publish` with no rebuild.
- Real keyless signing/provenance E2E on a protected tag and independent
  `slsa-verifier`/`cosign verify-attestation` coverage.
- Multi-image/matrix attestation and SBOM-as-attestation are later increments.

## History snapshot

- Base: `9f24c26` (`feat: add SBOM, vulnerability, and VEX scan stage`).
- Branch: `feat/attest-stage`.
- Commits: `a6ca917` (stage), `b03b91c` (SLSA completeness fix), `f7e4c98`
  (skip semantics and test-name clarification).
- Current change: new keyless attestation/provenance stage, ADR-0011, tests,
  pipeline wiring, and docs. No tool-version or lockfile changes.
- Review: `review-muse` reported no merge-blocking issues after `b03b91c` and
  again after `f7e4c98`; PR #12 merged with a squash commit.
