# ADR-0014: Fixture consumer repositories and self-test harness

- Status: Accepted
- Date: 2026-12-16

## Context

`ci-gates` validates consumer workflows, tasks, pins, lockfiles, and Dockerfiles
at the repository checkout root (`quality.yml`, `build.yml`, `image.yml`,
`contract-check.sh`, `pin-lint.sh`). While unit tests (`bats`) cover gate
scripts with faked tools and `act` gives local YAML smoke feedback (ADR-0008),
live end-to-end validation of cross-repo `workflow_call`, GHCR pushes, GitHub
OIDC token issuance, keyless Fulcio/Rekor signing, `github.ref_protected`
rulesets, protected-tag digest promotion, and independent consumer verification
requires real consumer GitHub workflows.

Before scaffolding fixture consumers, several structural gaps were identified:

- Keeping fixtures as subdirectories inside `ci-gates` would require adding a
  `consumer_path` surface across all stage workflows and scripts, diverging from
  real consumer layout.
- Pinning fixture workflows solely to `@v1` prevents `self-test` on a `ci-gates`
  pull request or candidate commit from exercising the modified platform code
  (because `job.workflow_sha` checks out the called ref).
- `workflow_dispatch` runs on branch refs (`refs/heads/*`), so it cannot trigger
  `publish` (which requires `github.ref_protected` and `refs/tags/*`) and does
  not exercise the `BASE_SHA..HEAD_SHA` pull-request paths in `secret-scan` and
  `commit-lint`.
- `publish.sh` enforces write-once release tags, so a fixed tag such as
  `single-image-v1.0.0` cannot be re-promoted across repeated E2E runs.
- On GitHub Free, branch and tag protection rulesets apply only to public
  repositories; a private fixtures repository would evaluate
  `github.ref_protected` as `false` and silently skip `attest`, `verify`, and
  `publish`.
- Asserting only overall workflow failure on negative fixtures hides regressions
  where an upstream gate (such as `commit-lint` or `mise lock --check`) fails
  before reaching the intended security gate (`secret-scan` or `scan`).
- Full `multi-image` support still requires per-target artifact naming and
  multi-target pipeline outputs, even after scoping `pipeline.yml` concurrency
  by `image_name` and `image_target`.

## Decision

Adopt a separate public `ci-gates-fixtures` repository with one consumer root
per branch and a dedicated platform `self-test` harness:

- **Separate public fixtures repository:** Host consumer fixtures in a dedicated
  public `ci-gates-fixtures` repository, one complete consumer root per branch
  (`app`, `single-image`, `positive-vex`, and `negative-*`), instead of adding a
  `consumer_path` input or merging fixtures into `ci-gates` before `v1.0.0`.
- **Canonical `@v1` + ephemeral SHA-pinned test refs:** Keep canonical fixture
  branches pinned to `@v1` for released-baseline compatibility, and have
  `self-test` dispatch ephemeral test branches rewritten to `@<ci-gates-sha>`
  (a full 40-character commit SHA permitted by `pin-lint`) with Conventional
  Commit messages to test unmerged `ci-gates` commits.
- **Wildcard rulesets and per-run E2E tags:** Protect both canonical fixture
  branches/tags and ephemeral E2E patterns (such as `e2e/*/single-image` and
  `single-image-e2e-*`) so `github.ref_protected` is `true` without admin API
  mutations, and push a unique tag per E2E run to test `publish` and
  `consumer-verify.yml` repeatedly without violating write-once tag policy.
- **Explicit PR-range and per-job assertions:** Exercise at least one PR-triggered
  fixture flow to cover `BASE_SHA..HEAD_SHA` scanning, require every negative
  fixture to pass all upstream stages, and assert exact per-job conclusions and
  artifacts against a committed fixture manifest (`fixtures.json`).
- **Defer `multi-image` fixture until artifact isolation lands:** Scope
  `pipeline.yml` concurrency by `image_name` and `image_target` now, and defer
  the `multi-image` fixture until stage artifact names (`scan-results`,
  `attest-results`, `verify-results`, `publish-results`) and pipeline outputs
  support multiple targets per run.

## Rationale

Keeping `ci-gates-fixtures` separate and root-based preserves the exact public
consumer contract (`docs/onboarding.md`) and exercises authentic cross-repo
trust boundaries. Ephemeral SHA-pinned branches plus unique protected E2E tags
allow `self-test` to validate live `ci-gates` changes end-to-end without
weakening `pin-lint`, `commit-lint`, or write-once release tags. Per-job
assertions prevent false positives when an upstream gate breaks.

## Consequences

- `ci-gates-fixtures` must be public (or hosted on a plan supporting rulesets on
  private repos) so `github.ref_protected` works for `attest`, `verify`, and
  `publish`.
- `self-test` requires a narrowly scoped credential on
  `ci-gates-fixtures` only with `contents: write`, `pull_requests: write`,
  `actions: write` (dispatch and run observation), and `workflows: write`
  (ephemeral commits rewrite `.github/workflows/ci.yml`), plus metadata read;
  it must not grant ruleset or repository-administration privileges. Fork PRs
  to `ci-gates` skip remote fixture dispatch and remain gated by `ci.yml`.
- `negative-secret` must use a synthetic pattern flagged by `gitleaks` without
  being blocked on `git push` by GitHub Push Protection (or push protection must
  be configured for the fixture repository).
- `multi-image` remains a documented planned increment until matrix-safe
  artifact names and multi-target outputs are implemented.

## Amendment (2026-12-18)

The self-test credential scope above is corrected to require `actions: write`
and `workflows: write` in addition to `contents: write` and
`pull_requests: write`. The harness lists and dispatches Actions runs
(`actions: write` includes read), and its ephemeral branch commits rewrite
`.github/workflows/ci.yml`, which requires `workflows: write` to push. Metadata
read is mandatory for fine-grained tokens. The credential remains limited to
`ci-gates-fixtures` with no ruleset or administration permission.

`CI_GATES_FIXTURES_TOKEN` also has a maximum 90-day lifetime and is rotated at
least every 90 days, and immediately on suspected exposure, scope change, or
owner/identity change. Rotation creates a replacement with the same
least-privilege scopes, updates the repository secret, verifies a live self-test
or release dispatch, then revokes the old token. The token is never committed,
logged, or pasted.
