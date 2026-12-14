# feat/verify-publish-stage — task list

## Scope

Complete the M3 pipeline stages after `attest`:

- `verify.yml` and `scripts/verify.sh` perform the in-run smoke check: keyless
  `cosign verify` pinned to the platform `attest.yml` workflow path, GitHub OIDC
  issuer, and caller repository/ref/commit/event claims, then
  `cosign verify-attestation` plus validation of the SLSA v0.2 statement digest,
  source, exact builder commit, and build type. The job is read-only
  (`contents: read`, `packages: read`) and produces a sanitized `verify-results`
  artifact and outputs.
- `publish.yml` and `scripts/publish.sh` promote the verified digest on
  protected Git tags. They re-run verification, reject non-tag refs, `latest`,
  and `sha-*` tags, refuse to overwrite an existing tag pointing at a different
  digest (same digest is idempotent), copy the digest to the Git tag with
  `crane copy --no-clobber`, and require the promoted tag to resolve back to the
  digest. No rebuild, no consumer tasks, no `id-token: write`.
- Wire `verify` and `publish` into `pipeline.yml` in fixed order with outputs.
- Add ADR-0012, script tests, actionlint ignores, and docs updates.

Out of scope: consumer-facing `verify.yml` workflow and trust-policy guide,
multi-image/matrix verification/promotion, cross-run promotion by an input
digest, and live Sigstore/GHCR E2E.

## Decisions

- Promotion happens only for a protected Git tag and targets that exact tag
  (`TARGET_TAG == GITHUB_REF_NAME`). Consumers trigger the pipeline on tag
  pushes or release events; no extra pipeline input is required.
- Both `verify.yml` and `publish.yml` derive the expected certificate identity
  from `job.workflow_repository`/`job.workflow_sha`; the publisher re-verifies
  rather than trusting a caller-supplied "verified" claim.
- Verification validates the in-toto SLSA statement (`subject` digest,
  `predicateType`, builder, build type, source URI and commit) after pinning
  the certificate identity/issuer; predicate fields alone are never trusted.
- Registry auth uses a temporary `DOCKER_CONFIG` populated by
  `crane auth login --password-stdin`; `GITHUB_TOKEN`/`GITHUB_ACTOR` are removed
  before cosign runs and `COSIGN_*`/`SIGSTORE_*`/`TUF_*`/`CRANE_*` config is
  scrubbed.
- Published tags are treated as write-once: an existing tag with a different
  digest fails; an existing tag with the same digest succeeds without rewriting.
  `--no-clobber` narrows the check-then-tag race (with pipeline concurrency and
  registry-side immutability as additional controls), and a post-promotion
  digest check detects a clobber and proves the tag resolves to the attested
  digest.

## Tasks

- [x] Add `.agent/decisions/0012-in-run-verification-and-digest-promotion.md`.
- [x] Add `.github/workflows/verify.yml` and `scripts/verify.sh`.
- [x] Add `.github/workflows/publish.yml` and `scripts/publish.sh`.
- [x] Add `tests/scripts/verify.bats` and `tests/scripts/publish.bats`.
- [x] Wire `verify` and `publish` into `pipeline.yml` after `attest`.
- [x] Update actionlint ignores and ADR index.
- [x] Update onboarding, architecture, security, testing, technical traps, and
      AGENTS.
- [x] Run full tests and static/pin/secret checks.
- [ ] Push, open PR, review with `review-muse`, and merge when clean.

## Checks

- `./bin/mise run test:scripts`: 155/155 tests pass, including 26 `verify`
  tests and 21 `publish` tests.
- `actionlint`, `yamlfmt -lint`, `typos`, `shellcheck`, and `shfmt -d` pass.
- `pin-lint`, `remote-exec-lint`, `mise lock --check`, `run-manifest`,
  `commit-lint`, and `secret-scan` pass.
- `git diff --check` passes.
- Not exercised locally: real Sigstore/Fulcio/Rekor verification, GitHub OIDC
  issuance, GHCR signature reads, protected-tag promotion, and workflow execution
  under GitHub Actions.

## Follow-ups

- Consumer independent verification workflow and trust-policy guide.
- Real keyless verification and protected-tag promotion E2E.
- Multi-image/matrix verification and promotion.
- Fixture consumer repos and self-test workflow.

## History snapshot

- Base: `835f4ef` (`feat: add keyless attestation and provenance stage`).
- Branch: `feat/verify-publish-stage`.
- Current change: new in-run verification and immutable digest publish stages,
  ADR-0012, tests, pipeline wiring, and docs. No tool-version or lockfile changes.
