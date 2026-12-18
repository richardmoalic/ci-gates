# Testing Strategy

Testing requirements for `ci-gates`. This expands the summary in
[`AGENTS.md`](../AGENTS.md) §6. Scope is in [`docs/PRD.md`](PRD.md); acceptance
scenarios are in [`docs/delivery-and-acceptance.md`](delivery-and-acceptance.md).

## 1. Principle

`ci-gates` is product code, so it is tested like product code: on every change,
with positive **and** negative cases, on the architectures consumers use. A gate
is not "done" until a failing fixture proves it fails when it should and passes
when it should.

## 2. Test layers

| Layer | What | Runs |
|---|---|---|
| Unit | Gate scripts: `pin-lint`, `lock-check`, run-manifest generation, `secret-scan`, `commit-lint`, `build-image`, `scan`, `attest`, `verify`, `publish`, `release-platform` | Every PR |
| Static shell lint | `shellcheck` on tracked shell scripts discovered by shebang | Every PR |
| Self-test harness | Manifest selection, trigger mapping, pin rewriting, lockfile sync, cleanup, and exact run assertions using fake `gh` and local git repositories | Every PR |
| Fixture E2E | Live pipeline against public fixture consumer branches | Trusted PRs and `v*` release tags; fork PRs skip and missing `CI_GATES_FIXTURES_TOKEN` emits a notice and skips live execution |
| Negative security/policy | Inputs that must be rejected | Every PR |
| Portability | Locked install and identical tool inventory on `linux-x64`/`linux-arm64`, clean and warm cache | Every PR (matrix) |
| Local workflow smoke | `act` dry-run and local quality run | Developer local (optional) |
| Release E2E | Digest promotion, signing, attestation, consumer verification on a tag | Release candidate |

## 3. Unit tests

- `pin-lint`:
  - Pass: full-SHA actions, local and `$/` self references, protected semver
    reusable workflow tags, digest-pinned workflow/service/Dockerfile base images
    (plus `scratch` and multi-stage `AS` aliases), and `mise.toml` `git::`/`oci::`
    includes pinned to a full SHA, semver/major tag, or `@sha256` digest.
  - Fail: action tags or branch refs, `:latest`, undigested workflow/Dockerfile
    images, variable Dockerfile `FROM` refs, `releases/latest`, floating `?ref=`
    or unpinned `oci::`/`zip::` includes in `mise.toml`.
- No unverified remote execution: `remote-exec-lint` rejects `curl | sh`,
  `wget | bash`, and shell process substitution from a download in workflow and
  script fixtures (separate from pin-lint).
- `lock-check`: manifest and lockfile in sync; fail on drift in either direction.
- Run manifest: exactly one valid JSON object; no appended text; stable keys.
- `secret-scan`: the canonical gitleaks wrapper fails on a fixture secret in
  both staged and committed-history modes, passes on a clean repository,
  propagates the gitleaks exit code, and fails with an actionable error when
  gitleaks is unavailable. The local hook passes `--staged`; CI scans full
  history on pushes and the PR commit range on pull requests. Both call the same
  `secret-scan` task.
- `commit-lint`: validates HEAD or a `base..head` range, treats an all-zero base
  as HEAD-only, rejects non-Conventional messages, works without a global git
  identity, and fails with an actionable error when cocogitto or the git work
  tree is unavailable.
- `build-image`: lowercases and validates the GHCR image path, rejects missing
  or outside-repository Dockerfile/context paths and multi-platform requests,
  passes the token only through Docker login stdin, builds and pushes
  `sha-<short>`, reads the registry digest with `crane`, and writes image
  outputs. Negative fixtures cover fork pull requests, missing
  Docker/daemon/token, and invalid image paths. Tests use fake Docker and crane
  binaries; no registry is contacted.
- `scan`: scans an image by digest or a validated repository path; rejects
  missing digests, outside-repository/multi-line `ci:scan-target` output,
  invalid severities, and unavailable scanners; generates SPDX and CycloneDX
  SBOMs; gates the generated CycloneDX SBOM for non-container targets and the
  image digest for containers; passes `--ignore-unfixed`, severity, disabled
  ignore files, an empty ignore policy, and VEX arguments to Trivy; scrubs
  scanner config environment variables; logs in to GHCR with the token on
  stdin and keeps it out of `ci:scan-target`; runs scanners outside the
  consumer workspace with empty configs; converts JSON to SARIF; writes outputs
  and a summary; fails on unexempted findings; and keeps OSV advisory failures
  and missing reports non-blocking. VEX fixtures cover a valid `not_affected`
  statement, missing/unsupported justifications, missing document fields, an
  invalid status, an `affected` statement without an action, expired, future,
  and non-UTC timestamps, custom/missing/default VEX paths, and untracked or
  modified VEX files. Tests use fake scanners and do not contact registries or
  vulnerability databases.
- `attest`: signs only a validated GHCR image under the repository owner and a
  `sha256` digest; rejects unprotected refs, pull-request refs, missing/mismatched
  image inputs, a checkout that differs from `GITHUB_SHA`, and missing platform
  provenance metadata; negates a tagged/mutable image reference. It logs in to
  GHCR with the workflow token on stdin, removes the token/actor before cosign
  runs, scrubs `COSIGN_*`/`SIGSTORE_*`/`TUF_*` environment configuration, and
  invokes keyless `cosign sign` plus `cosign attest --type slsaprovenance`
  against `image_ref@image_digest`. It asserts the generated predicate has the
  builder, build type, source ref/commit, materials, and completeness fields,
  writes outputs/summary/provenance without secrets, and fails actionably on
  login, signing, attestation, or missing tools. Tests use fake cosign and Docker
  binaries and do not contact Sigstore, Rekor, GHCR, or OIDC.
- `verify`: pins the Fulcio certificate identity to the platform `attest.yml`
  workflow path and the GitHub OIDC issuer, pins the caller repository, ref,
  commit, and event through the certificate claims, and validates the image
  ref/digest, GHCR owner, source ref/commit, and platform metadata; rejects
  missing/mismatched inputs, tagged references, malformed digests, pull-request
  refs, empty/malformed attestations, a different subject digest, a different
  source commit/ref, a different builder, build type, image parameter, or
  predicate type; accepts JSON-lines and array-form attestation output; logs in
  with the token on stdin, removes the token/actor before cosign runs, and scrubs
  `COSIGN_*`/`SIGSTORE_*`/`TUF_*`/`CRANE_*` environment configuration; writes a
  sanitized report, summary, and outputs; and fails actionably on login,
  signature, attestation, or missing-tool errors. Consumer mode accepts explicit
  expected source repository/ref/commit/event and builder commit, derives the
  GHCR owner from the expected source repository, resolves an optional release
  tag with `crane digest` and requires it to match the pinned digest, rejects
  `latest`, `sha-*`, invalid tags, malformed events, unsupported modes, and
  resolution failures, and writes the `consumer-verify-results` report. Tests
  use fake cosign and crane binaries and do not contact Sigstore, Rekor, GHCR, or
  OIDC.
- `publish`: promotes only a validated GHCR digest on a protected Git tag; rejects
  unprotected refs, branch refs, a target tag that differs from the checked-out
  tag, `latest`, `sha-*`, invalid OCI tags, missing/mismatched image inputs, and
  images outside the owner; refuses to overwrite an existing tag at a different
  digest; treats the same digest as idempotent; fails when inspection, login,
  copy, or the post-promotion digest check fails; does not mistake a `404`
  substring in a tag name for a missing tag; logs in with the token on stdin;
  and writes report, summary, and outputs without secrets. Tests use a fake
  crane binary and do not contact GHCR.
- Lefthook delegation: every pre-commit and commit-msg command must invoke a
  `mise` task; a config test rejects raw tool commands and missing tasks.
- Contract check: missing/renamed `ci:*` tasks, missing `bin/mise`/`mise.toml`/
  `mise.lock`, or missing/commented-out `ci.toml` baseline includes produce an
  explicit, named error rather than an opaque shell failure; optional
  capabilities are emitted as outputs.
- Shell lint: tracked files under `bin/` and `scripts/` are discovered by
  shebang and checked with `shellcheck`; extensionless wrappers such as
  `bin/mise` are included.
- Self-test assertions (`scripts/self-test-assert.sh`): accepts positive
  non-container and container runs, negative failures confined to the intended
  stage, skipped container-only stages, consumer-verification failures, and
  required artifacts; rejects missing, wrong, or unexpected stage jobs, missing
  or expired artifacts, unexpected or missing consumer verification, incomplete
  runs, and fixtures absent from the manifest.
- Self-test orchestration (`scripts/self-test.sh`): dry-run selection excludes
  planned fixtures and rejects explicitly requested planned fixtures; trigger
  mapping selects tags for publishing fixtures, PRs for non-container fixtures,
  and branch dispatch for non-publishing container fixtures; integration tests
  verify pin rewriting, commit creation, lockfile sync (skipped for
  `negative-lock`/`negative-pin`), PR close and branch cleanup, write-once tag
  retention, and cleanup after assertion failure using a local bare git repo and
  fake `gh`.
- Platform release (`scripts/release-platform.sh`): creates SSH-signed annotated
  semver and moving major tags, verifies signatures against the derived public
  key, pushes both tags atomically, generates Conventional Commit release notes
  for the new range, and creates the GitHub release with notes; rejects missing
  signing keys, malformed versions, non-main refs, mismatched commits, existing
  immutable version tags, older versions, non-Conventional commits, invalid
  keys, backwards major-tag moves, and reports GitHub release failures after a
  successful tag push. Tests use local Git repositories, throwaway SSH keys, and
  fake `gh`; no tag or release is published remotely.
- Release workflow permissions: `workflow-permissions.bats` asserts the
  platform-only release workflow is `workflow_dispatch` only, starts from
  `permissions: {}`, grants the tag/release job only `contents: write`, pins
  checkout with `persist-credentials: false`, and grants a separate fixture
  job only `actions: write`/`contents: read` to dispatch the tag self-test.

Use table-driven tests with positive and negative fixtures for each script. Run
them with `./bin/mise run test:scripts`.

## 4. Stage workflow validation

`actionlint` validates the entry and stage workflows statically, including input
and output wiring. Actionlint 1.7.12 predates GitHub's `$/` self reference and
`job.workflow_*` contexts, so `.github/actionlint.yaml` carries narrow per-file
ignores for the stage workflows and the entry workflow. Remove those ignores
when actionlint supports the syntax. `tests/scripts/workflow-permissions.bats`
also asserts that `self-test.yml` starts from empty permissions, grants the
fixture job only `contents: read`, skips fork PRs, emits a notice and skips live
steps when `CI_GATES_FIXTURES_TOKEN` is absent, and exposes the token only to
the credential-check and live self-test steps.

The build stage splits trust: `build.yml` only reads contents and runs
`ci:build`/`ci:test`; the optional `image.yml` job alone gets `packages: write`.
Non-container consumers call `pipeline-noncontainer.yml`, which has no image,
attest, verify, or publish jobs and calls `scan-noncontainer.yml` without
`packages: read`, so they never grant registry or OIDC write scopes. The
container `pipeline.yml` keeps `scan.yml` with `packages: read` for private
image pulls. GitHub validates caller job permissions as a hard ceiling at
startup, so `tests/scripts/workflow-permissions.bats` asserts the non-container
entry and scan stage never request `packages` or `id-token` permissions. The
scan stage adds only `security-events: write` (plus `actions: read` for
private-repository SARIF) and does not receive registry or consumer secrets. It
removes the platform checkout before scanning. The attest stage is called only
when an image exists and the pipeline ref is protected; its job has only
`contents: read`, `packages: write`, and `id-token: write`, stages its script
outside the workspace, removes the platform checkout before signing, and
repeats the protected-ref check in the script. Non-container and unprotected
runs skip without using signing permissions. The verify stage is read-only
(`contents: read`, `packages: read`),
stages its script outside the workspace, and runs only after a successful
attestation. The publish stage is called only on protected Git tags after
verification; it has only `contents: read` and `packages: write`, re-runs
verification before promoting, and refuses to overwrite a release tag. The
consumer verification workflow is read-only (`contents: read`,
`packages: read`), requires an image digest, and accepts the expected source and
builder claims; it is not called by the entry pipeline. Static validation
confirms the permission split, skip conditions, and output wiring but cannot
prove GHCR accepts signatures, GitHub issues an OIDC token, or a tag is
promoted; fixture consumers and same-repository protected-tag runs must cover
those end to end. Fork PRs cannot receive `security-events: write` or push
images, so SARIF stays in the run artifact and attestation/promotion are skipped
there.

The self-test harness is implemented in `.github/workflows/self-test.yml`,
`scripts/self-test.sh`, and `scripts/self-test-assert.sh`. It runs on trusted
same-repository PRs, `v*` release tags, and manual dispatches; fork PRs skip the
job, and missing `CI_GATES_FIXTURES_TOKEN` emits a notice and skips live
execution. The credential is scoped to `ci-gates-fixtures` with
`contents: write`, `pull_requests: write`, `actions: write`, and
`workflows: write`, plus metadata read; it expires within 90 days and is
rotated at least every 90 days (see `docs/security.md`). All ten canonical
fixture branches are active at `@v1`/`?ref=v1` after fixture promotion PRs
#63–#72, and fixture metadata PR #73 marks them `active`. Live harness execution
is configured and validated: PR run `50326032849` passed all ten fixtures at
`5fb296e`, and post-release dispatch `50334194461` passed all ten on `v1.0.0`
(`01abab3`). The initial post-release
dispatch `50330926188` failed on a transient upstream `git-upload-pack` HTTP 403
in `negative-consumer-verify`'s image job; a new dispatch was used because
write-once E2E tags cannot be reused. Earlier manual protected-tag runs provide
supporting evidence for `single-image` (quality through publish plus independent
`verify`, all five artifacts; run `50190151125`), `positive-vex` (quality through
publish, all artifacts; run `50187635427`), and `negative-consumer-verify`
(pipeline succeeds through publish; independent `verify` fails and retains
`consumer-verify-results`; run `50187635405`).

Platform self-release is implemented separately in
`.github/workflows/release.yml` and `scripts/release-platform.sh`; it is never
called by consumer workflows. Its release job gets only `contents: write` and
requires `PLATFORM_TAG_SIGNING_KEY` for SSH-signed annotated tags. Because tag
pushes made with `GITHUB_TOKEN` do not trigger `push` workflows, a separate
least-privilege job explicitly dispatches `self-test.yml` on the new release tag
with `actions: write` and `contents: read`. The release workflow cannot be
treated as live evidence until the signing key and fixture credential are
configured and a real `v*` release tag is exercised.

## 5. Fixture consumer repos

Live E2E fixtures live in a separate public `ci-gates-fixtures` repository, with
one complete consumer root per branch (ADR-0014).

| Fixture | Shape | Proves |
|---|---|---|
| `app` | Non-container application calling `pipeline-noncontainer.yml` with minimal permissions | Build/test and scan pass; image, attest, verify, and publish are absent/skipped |
| `single-image` | One container image calling `pipeline.yml` + same-run `consumer-verify.yml` | Build → image push → dual SBOM → scan → attest → verify → promote digest → independent verify |
| `positive-vex` | Known fixed HIGH/CRITICAL CVE with valid `.vex/vex.json` | Matching `not_affected` statement suppresses the finding and appears in `summary.md` |
| `negative-contract` | Missing required `ci:test` task | `quality` fails in `contract-check` with explicit task name |
| `negative-pin` | Floating action tag / `:latest` Dockerfile base / floating `mise.toml` include | `quality` fails in `pin-lint` |
| `negative-lock` | Out-of-sync `mise.toml` and `mise.lock` | `quality` fails at `mise lock --check` |
| `negative-secret` | Synthetic leaked secret (PR + push) | `quality` passes; `secret-scan` fails on full history and `BASE_SHA..HEAD_SHA` |
| `negative-cve` | HIGH/CRITICAL finding without VEX | `quality`/`secret-scan`/`build` pass; `scan` fails and retains `scan-results` / SARIF |
| `negative-vex` | Invalid, expired, or non-matching `.vex/vex.json` | `quality`/`secret-scan`/`build` pass; `scan` fails with an actionable error |
| `negative-consumer-verify` | Mismatched `source_digest`, `builder_sha`, or `image_tag` | `consumer-verify.yml` fails closed |
| `multi-image` *(planned)* | Matrix of images | Deferred until `ci-gates` supports per-target artifact names and multi-target outputs |

Fixture execution rules:

- Canonical fixture branches pin `@v1`/`?ref=v1` and are `active`; the pre-v1
  bootstrap phase was promoted through reviewed fixture PRs #63–#72 (fixture
  ADR-0005). The `self-test` harness tests unmerged `ci-gates` commits by
  pushing ephemeral SHA-pinned branches (`@<ci-gates-sha>` with Conventional
  Commits) and unique protected E2E tags (`single-image-e2e-*`).
- Wildcard repository rulesets on the public `ci-gates-fixtures` repository
  protect both canonical and ephemeral E2E refs so `github.ref_protected` is
  `true` for `attest`, `verify`, and `publish`.
- `self-test` reads schema-v2 `fixtures.json` from the fixture repository's
  `main` branch and runs every `bootstrap` or `active` fixture unless
  `SELF_TEST_FIXTURES` selects a subset; planned fixtures are skipped and
  explicitly requesting one fails. Each ephemeral branch rewrites platform
  workflow and baseline pins to the candidate full SHA, syncs `mise.lock` unless
  the fixture is `negative-lock` or `negative-pin`, and commits
  `test: self-test <fixture> <run-id>`.
- Trigger mapping follows the manifest: fixtures whose `publish` expectation is
  `success` run through a unique protected tag; non-container fixtures (and
  `negative-secret`) run through a PR from the ephemeral branch to the fixture
  repository's metadata `main` branch so `BASE_SHA..HEAD_SHA` scanning includes
  the fixture branch changes; other container fixtures use branch dispatch.
  PR fixture branches overlay the fixture root on latest metadata `main`,
  preserving metadata-only files to avoid delete/modify conflicts.
- The harness closes pull requests before deleting ephemeral branches even when
  assertions fail, and retains write-once E2E tags for audit. It verifies the run
  event and head SHA before asserting exact per-job conclusions, consumer
  verification, required artifacts, and overall conclusion. Missing jobs,
  skipped expected signing/promotion, expired artifacts, or unexpected stages
  fail with explicit fixture/stage messages.
- `self-test` asserts exact per-job conclusions and artifact presence rather than
  overall workflow failure so upstream `quality` errors cannot mask a broken
  downstream negative fixture. For `pipeline-noncontainer.yml`, container-only
  stages absent from the entry count as `skipped` in fixture manifests (ADR-0015).
- Dry-run (`SELF_TEST_DRY_RUN=true`) and local `act` runs are planning or smoke
  tooling only; they do not satisfy live fixture E2E or release validation.

## 6. Correctness dimensions

- **Security correctness** — do the tools achieve their goal? Verify that the
  vulnerability gate actually blocks, the secret scan actually fails, and a
  valid VEX statement actually exempts (and an invalid one does not).
- **Supply-chain integrity** — is the published image the one that was built,
  tested, signed, and attested? Confirm digest promotion does not rebuild.

## 7. Reproducibility and portability

- The same locked tools resolve on `linux-x64` and `linux-arm64`.
- Verify with a clean runner and a warm cache; the `ci-tools.json` inventory must
  be identical in both.
- Lockfile must include the platform set (`linux-x64`, `linux-arm64`, `macos-*`).
  The `macos-*` entries support local developer reproducibility; CI verifies
  `linux-x64` and `linux-arm64`.

## 8. Regression policy

- Every bug fix adds a regression test where practical.
- A gate fix is complete only when a failing fixture shows the corrected
  behavior.
- Never weaken, skip, or warn-ify a gate to make the suite pass; fix the gate or
  the fixture.

## 9. Local workflow smoke testing

`act` gives optional local feedback on the self-CI workflow; it is not a test
gate. Use `./bin/mise run ci:local:dry` for workflow/event validation and
`./bin/mise run ci:local` for a Docker run. CodeQL, attestation, publish,
consumer verification, and platform self-release remain GitHub-only. See
[`docs/local-workflow-testing.md`](local-workflow-testing.md) and ADR-0008.

Related ADRs: 0001, 0002, 0005, 0006, 0008, 0009, 0010, 0011, 0012, 0013, 0014,
0015.
