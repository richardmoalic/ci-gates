# Architecture

Implementation-level architecture for `ci-gates`. ADRs in
[`.agent/decisions/`](../.agent/decisions/) remain authoritative for decisions;
this document describes the intended repository and pipeline shape and marks
what is implemented versus planned.

## 1. Boundaries

`ci-gates` owns shared delivery controls:

- repository hygiene and policy gates;
- secret scanning;
- generic build/test orchestration through consumer tasks;
- SBOM generation, vulnerability/VEX gating, and SARIF;
- signing, provenance, and in-run smoke verification;
- immutable digest promotion;
- consumer verification guidance and platform self-testing.

Consumers own language runtimes and:

- `ci:build`, `ci:test`, and optional `ci:lint`, `ci:package`,
  `ci:scan-target`;
- application versioning and release management;
- their own independent verification trust policy.

The platform release lifecycle is separate from the consumer pipeline. See
ADR-0009.

## 2. Pipeline stages

The reusable container pipeline (`pipeline.yml`) composes eight stages in fixed
order:

```text
quality -> secret-scan -> build -> image -> scan -> attest -> verify -> publish
```

The non-container entry (`pipeline-noncontainer.yml`) composes only
`quality -> secret-scan -> build -> scan` and uses a minimal-permission scan
stage (`scan-noncontainer.yml`). GitHub enforces caller job permissions as a
compile-time ceiling across nested reusable workflows, even for skipped jobs
(ADR-0015); splitting the entry by permission profile lets non-container
consumers grant only `actions: read`, `contents: read`, and
`security-events: write` without ever requesting `packages` or `id-token`
write scopes.

| Stage | Responsibility |
|---|---|
| `quality` | commit hygiene, lint, pin-lint, lock-check, contract check |
| `secret-scan` | full-history scan of the checked-out branch (`HEAD`) or explicit PR commit range; fail fast |
| `build` | consumer `ci:build` / `ci:test`; optional container produces `sha-<short>` |
| `scan` | SPDX + CycloneDX SBOM, vulnerability + VEX gate, SARIF |
| `attest` | sign the digest and create provenance on protected refs |
| `verify` | in-run smoke verification; consumer verification uses a separate trust policy |
| `publish` | validate and re-tag the built digest; no rebuild |

There is no shared `release` stage. Consumer application release is outside the
platform pipeline. Platform self-release is a separate, platform-only workflow
(`.github/workflows/release.yml`) that produces SSH-signed semver tags,
generates release notes from Conventional Commits, and moves the major tag;
release-please is optional and platform-only (ADR-0009). The workflow is manual
`workflow_dispatch` on `main`, validates the checkout with
`scripts/release-platform.sh`, pushes `vX.Y.Z` and `vX` atomically with a lease,
creates the GitHub release, and explicitly dispatches `self-test.yml` on the
new tag because `GITHUB_TOKEN` tag pushes do not trigger push workflows. It
requires the `PLATFORM_TAG_SIGNING_KEY` secret; see
[`docs/release.md`](release.md).

The `build` stage runs `ci:build` and `ci:test` through `build.yml` in a
least-privilege job. The container entry (`pipeline.yml`) additionally calls
`image.yml` when `image_name` is set; its isolated `packages: write` job builds
the consumer Dockerfile, pushes `ghcr.io/<owner>/<image>:sha-<short>`, and
outputs the registry digest. The image job does not run consumer tasks, so
Dockerfiles must be self-contained (use a multi-stage build) and `pin-lint`
enforces `@sha256` base-image pinning on tracked `Dockerfile*` files as well as
pinned refs on `mise.toml` remote includes. Non-container consumers call
`pipeline-noncontainer.yml` and never grant `packages: write` or
`id-token: write`. `pipeline.yml` scopes its concurrency key by `image_name`
and `image_target`, but stage artifacts (`scan-results`, `attest-results`,
`verify-results`, `publish-results`) and scalar pipeline outputs remain
single-target; multi-platform and multi-image support are later additions.

The `scan` stage runs after the build (and, for containers, the image job). It
scans `image_ref@image_digest` for container consumers and a repository path for
non-container consumers, generating SPDX and CycloneDX SBOMs with Syft, gating
Trivy findings from the image digest or the generated CycloneDX SBOM under the
configured severity and unfixed policy, validating an OpenVEX document,
converting JSON to SARIF, and uploading bounded artifacts. Scanners run from a
temporary working directory with an explicit empty Syft config, `--config ""`
and `--ignore-policy ""` for Trivy, and a scrubbed scanner environment, so
consumer `.syft.yaml`/`.trivy.yaml`, `SYFT_*`/`TRIVY_*` env, and ignore files
cannot alter the SBOM or gate. VEX remains the only exemption mechanism.
The container scan job needs `security-events: write` for SARIF and
`packages: read` to pull private GHCR images; it logs in with the workflow token
via stdin. The non-container `scan-noncontainer.yml` stage omits `packages: read`
and never logs in to a registry. Fork PRs keep SARIF in the run artifact because
GitHub does not grant that permission to fork tokens.
The optional OSV advisory scan runs only after the blocking gate passes and
cannot change the verdict.

The `attest` stage signs the immutable `image_ref@image_digest` with keyless
Sigstore (`cosign` + Fulcio/Rekor) and attaches SLSA v0.2 provenance. It runs
only for container consumers on protected branches/tags (`github.ref_protected`)
and only after the scan verdict passes. The attest job has only `contents: read`,
`packages: write`, and `id-token: write`; it runs no consumer tasks, stages its
script outside the workspace, removes the platform checkout before signing, and
scrubs `COSIGN_*`/`SIGSTORE_*`/`TUF_*` environment configuration. GHCR writes go
through a temporary Docker config populated with `--password-stdin`; the
workflow token is removed from the environment before cosign runs. The
provenance predicate is written to an `attest-results` audit artifact, while the
registry digest and its signatures/attestations remain the contract.

The `verify` stage is a read-only smoke check. It pins the Fulcio certificate
identity to the platform repository's `attest.yml` workflow path and the GitHub
OIDC issuer, and pins the caller repository, ref, commit, and event through the
certificate claims. It runs `cosign verify` and
`cosign verify-attestation --type slsaprovenance`, then validates the in-toto
statement's subject digest, exact builder commit, build type, and source
ref/commit. The job has only `contents: read` and `packages: read`, and writes a
sanitized `verify-results` artifact. It is not evidence of trustworthiness;
independent consumer verification remains the real trust path.

The `publish` stage promotes `image_ref@image_digest` to the protected Git tag.
It re-runs the same signature/provenance verification in the publish job, rejects
non-tag refs, `latest`, and `sha-*` targets, refuses to overwrite a tag that
already points at a different digest, copies with
`crane copy --no-clobber`, and requires the promoted tag to resolve back to the
verified digest. Re-promoting the same digest is idempotent. The job has only
`contents: read` and `packages: write`; it runs no consumer tasks, receives no
`id-token`, and never rebuilds.

`consumer-verify.yml` is the independent consumer trust path. Consumers call it
after publication or later from a manual/scheduled workflow with the expected
source repository, ref, commit, event, builder commit, and image digest. It
checks out the pinned ci-gates repository, installs tools from its committed
manifest and lockfile, reuses `verify.sh` in consumer mode, pins the same
certificate identity and issuer, validates the same SLSA statement, optionally
checks that a release tag resolves to the digest, and writes a
`consumer-verify-results` artifact. The job has only `contents: read` and
`packages: read`; it receives no `id-token`, does not write to the registry,
and runs no consumer tasks.

## 3. Repository shape

```text
.github/workflows/
  pipeline.yml          # implemented: container entry point (quality -> secret-scan -> build -> image -> scan -> attest -> verify -> publish)
  pipeline-noncontainer.yml # implemented: non-container entry point (quality -> secret-scan -> build -> scan)
  quality.yml           # implemented: internal stage
  secret-scan.yml       # implemented: internal stage
  build.yml             # implemented: build/test stage
  image.yml             # implemented: optional container image stage
  scan.yml              # implemented: container SBOM, vuln/VEX gate, SARIF stage
  scan-noncontainer.yml # implemented: non-container SBOM, vuln/VEX gate, SARIF stage
  attest.yml            # implemented: keyless signing + SLSA provenance stage
  verify.yml            # implemented: in-run signature/provenance smoke check
  publish.yml           # implemented: immutable digest promotion
  consumer-verify.yml   # implemented: independent consumer verification
  ci.yml                # implemented: platform self-CI quality
  codeql.yml            # implemented: platform CodeQL
  self-test.yml         # implemented: fixture E2E on trusted PRs and release tags
  release.yml           # implemented: platform-only signed semver/major tags and changelog
  release-please.yml    # optional platform-only release automation
.github/actions/setup/action.yml  # optional composite: locked mise install
mise/ci.toml            # implemented: baseline tool manifest
mise.lock               # implemented: multi-arch lockfile
bin/mise                # implemented: committed wrapper
scripts/
  pin-lint.sh           # implemented: action/image/release pin gate
  remote-exec-lint.sh   # implemented: reject curl/wget piped into a shell
  secret-scan.sh        # implemented: gitleaks wrapper for staged/history scans
  contract-check.sh     # implemented: validate required ci:* tasks
  commit-lint.sh        # implemented: validate HEAD or a commit range
  build-image.sh        # implemented: build/push the optional GHCR image
  scan.sh               # implemented: target resolution, SBOM, VEX, vuln gate, SARIF
  attest.sh             # implemented: validate, sign, attach provenance, outputs
  verify.sh             # implemented: pin keyless identity, verify signature and SLSA statement
  publish.sh            # implemented: protected-tag digest promotion without rebuild
  run-manifest.sh       # implemented: write ci-tools.json
  self-test.sh          # implemented: fixture self-test orchestrator
  self-test-assert.sh   # implemented: exact fixture assertion gate
  release-platform.sh   # implemented: signed platform tags, changelog, GitHub release
docs/
  architecture.md       # this document
  onboarding.md         # consumer contract and onboarding
  security.md
  testing.md
  technical-traps.md
.agent/decisions/       # authoritative ADRs
```

`ci.yml` is the platform's own quality workflow, not the consumer
`pipeline.yml`. `self-test.yml` runs on trusted same-repository pull requests,
`v*` release tags, and manual dispatch; fork PR jobs are skipped, and a missing
`CI_GATES_FIXTURES_TOKEN` emits a notice and skips live execution instead of
reporting a live pass. The credential is limited to `ci-gates-fixtures` with
`contents: write`, `pull_requests: write`, `actions: write`, and
`workflows: write`, plus metadata read; it expires within 90 days and is
rotated at least every 90 days (see `docs/security.md`). It starts from
`permissions: {}` and grants the fixture job only `contents: read`, with the
fixture credential exposed only to the credential check and live self-test
steps. `scripts/self-test.sh` reads
schema-v2 `fixtures.json` from the public `ci-gates-fixtures` repository,
selects `bootstrap`/`active` fixtures, creates ephemeral `e2e/<run-id>/<fixture>`
branches rewritten to the candidate full SHA, commits `test: self-test <fixture>
<run-id>`, and syncs lockfiles except for `negative-lock`/`negative-pin`.
Publishing fixtures run on protected E2E tags, non-container fixtures use PRs
against the fixture repository's metadata `main` branch, and other container
fixtures use branch dispatch. PR fixture branches are based on the latest metadata
`main` with the fixture root overlaid, so the PR merge ref is conflict-free,
preserves metadata-only docs to avoid delete/modify conflicts, and runs the fixture
workflow against the candidate commit. `scripts/self-test-assert.sh` checks exact
per-stage conclusions, consumer verification, artifacts, and overall result
against the manifest; cleanup closes PRs and deletes ephemeral branches while
retaining write-once tags.

Platform scripts are not copied into consumer repositories. Reusable stage
workflows check out the platform repository at the same commit as the called
workflow (`job.workflow_repository` / `job.workflow_sha`) and run the scripts
through the consumer's committed `bin/mise`, which provides the locked tools.
Nested stage calls use `$/` so they resolve to that same commit rather than a
floating branch or tag.

The container entry pipeline composes `quality`, `secret-scan`, `build`,
`image`, `scan`, `attest`, `verify`, and `publish`; independent verification is
a separate consumer-called workflow. The non-container entry ends at `scan`.
`ci:build` and `ci:test` always execute. The optional `image` job is a separate
workflow and caller job, so only container consumers grant `packages: write`; it
builds a self-contained Dockerfile without running consumer tasks. The scan jobs
stage their script outside the workspace and remove the platform checkout before
scanning so `.ci-gates` cannot enter the SBOM or vulnerability report.
Verification, consumer verification, and publication stage their scripts outside
the workspace as well; publication runs only on protected Git tags.

Canonical check commands live in `mise` tasks and their scripts. `lefthook`
and CI are triggers for those commands, not separate definitions. Every
pre-commit and commit-msg hook delegates to a `mise` task, and self-CI reuses
the same tasks for the checks it runs.

## 4. Consumer contract

The contract is public API but is not a standalone `CONTRACT.md`. It is
documented in [`docs/onboarding.md`](onboarding.md) and encoded in the pipeline
inputs, required `ci:*` tasks, and early contract validation in `quality`.

Consumers provide:

```text
.github/workflows/ci.yml   # calls pipeline-noncontainer.yml@v1 or pipeline.yml@v1
mise.toml                  # includes baseline + language tools + ci:* tasks
mise.lock                  # locked tool set
bin/mise                   # same committed wrapper
src/...
```

No `ci:release` task is required in v1. Consumers may add their own release
workflow outside the platform pipeline.

## 5. Optional components

- `.github/actions/setup/action.yml` is optional. It is a first-party composite
  action that can reduce repeated `./bin/mise install --locked` steps. It is not
  required for the architecture and must not bypass the lockfile.
- `scripts/pin-lint.sh` is required because it has custom gate logic and needs
  negative/positive tests.
- `scripts/scan.sh` is required because target resolution, dual SBOMs, VEX
  policy, gate verdicts, SARIF conversion, and outputs need positive/negative
  tests. VEX matching itself is delegated to Trivy; a separate policy engine is
  not justified yet.
- An `sbom.sh` wrapper is unnecessary; Syft runs in `scan.sh`.

## 6. Implementation status

| Area | Status |
|---|---|
| `mise` substrate, wrapper, lockfile | Implemented |
| Platform self-CI quality workflow | Implemented |
| CodeQL, Renovate, local `act` testing | Implemented |
| `pin-lint`, remote-exec lint, contract check, run manifest, secret scan, commit lint, image build, scan | Implemented |
| `pipeline.yml`, `pipeline-noncontainer.yml`, `quality`, `secret-scan`, `build`, `scan`, `scan-noncontainer`, `attest`, `verify`, `publish` | Implemented |
| Consumer verification workflow and trust-policy guide | Implemented; live protected-tag E2E passed on `single-image` run `50190151125` (all pipeline stages plus independent `verify`, five artifacts including `consumer-verify-results`); promoted `@v1` canonical branch run `50341401433` passed through `verify`, and post-release self-test fixture run `50334559706` passed the full tag path |
| `self-test`, fixture consumers | Harness implemented and live; all ten canonical fixture branches are active at `@v1`/`?ref=v1` (fixture PRs #63–#72) and fixture metadata PR #73 marks them `active`. PR self-test run `50326032849` at `5fb296e` and post-release run `50334194461` on `v1.0.0` (`01abab3`) asserted all ten fixtures; initial post-release run `50330926188` hit a transient `git-upload-pack` 403 in an image job and was replaced by a new dispatch. Manual protected-tag validation also passed for `single-image`, `positive-vex`, and `negative-consumer-verify` |
| Consumer onboarding/contract | Documented; contract check implemented; external maintainer onboarding validation pending |
| Platform self-release workflow | Implemented and exercised: run `50330835296` released signed `v1.0.0` and moving `v1` at `01abab3` with GitHub release and dispatched post-release self-test. Requires `PLATFORM_TAG_SIGNING_KEY` and `CI_GATES_FIXTURES_TOKEN` |

## Related ADRs

- ADR-0001: reusable entry workflow with modular stages (amended by ADR-0009 and ADR-0015)
- ADR-0002: consumer task contract over language detection
- ADR-0005: immutability gate and immutable digest promotion
- ADR-0006: two-level trust boundary
- ADR-0008: local workflow testing with act
- ADR-0009: separate platform release from the consumer pipeline
- ADR-0010: vulnerability gate and OpenVEX policy
- ADR-0011: keyless attestation and SLSA provenance
- ADR-0012: in-run verification and immutable digest promotion
- ADR-0013: independent consumer verification workflow and trust policy
- ADR-0014: fixture consumer repositories and self-test harness
- ADR-0015: permission-profile entry workflows
