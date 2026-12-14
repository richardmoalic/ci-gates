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
| Unit | Gate scripts: `pin-lint`, `lock-check`, run-manifest generation, `secret-scan`, `commit-lint`, `build-image` | Every PR |
| Static shell lint | `shellcheck` on tracked shell scripts discovered by shebang | Every PR |
| Fixture E2E | Whole pipeline against fixture consumer repos | Every PR + release tag |
| Negative security/policy | Inputs that must be rejected | Every PR |
| Portability | Locked install and identical tool inventory on `linux-x64`/`linux-arm64`, clean and warm cache | Every PR (matrix) |
| Local workflow smoke | `act` dry-run and local quality run | Developer local (optional) |
| Release E2E | Digest promotion, signing, attestation, consumer verification on a tag | Release candidate |

## 3. Unit tests

- `pin-lint`:
  - Pass: full-SHA actions, local and `$/` self references, protected semver
    reusable workflow tags, and `@sha256` images.
  - Fail: action tags or branch refs, `:latest`, undigested images, and
    `releases/latest`.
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
- Lefthook delegation: every pre-commit and commit-msg command must invoke a
  `mise` task; a config test rejects raw tool commands and missing tasks.
- Contract check: missing/renamed `ci:*` tasks or env vars produce an explicit,
  named error rather than an opaque shell failure; optional capabilities are
  emitted as outputs.
- Shell lint: tracked files under `bin/` and `scripts/` are discovered by
  shebang and checked with `shellcheck`; extensionless wrappers such as
  `bin/mise` are included.

Use table-driven tests with positive and negative fixtures for each script. Run
them with `./bin/mise run test:scripts`.

## 4. Stage workflow validation

`actionlint` validates the entry and stage workflows statically, including input
and output wiring. Actionlint 1.7.12 predates GitHub's `$/` self reference and
`job.workflow_*` contexts, so `.github/actionlint.yaml` carries narrow per-file
ignores for the stage workflows and the entry workflow. Remove those ignores
when actionlint supports the syntax.

The build stage splits trust: `build.yml` only reads contents and runs
`ci:build`/`ci:test`; the optional `image.yml` job alone gets `packages: write`.
Non-container consumers leave `image_name` empty, so the image workflow is not
called and they never grant registry write. Static validation confirms the
permission split and output wiring but cannot prove GHCR accepts the push.
Fixture consumers must cover that end to end.

Fixture consumer repositories remain the end-to-end gate. Until they land, the
stage workflows are statically checked only; do not treat actionlint success as
proof that a consumer pipeline ran.

## 5. Fixture consumer repos

| Fixture | Shape | Proves |
|---|---|---|
| `app` | Non-container application (`image_name` empty) | Build/test pass; image job skips cleanly |
| `single-image` | One container image | Build → image push → SBOM → scan → attest → promote digest |
| `multi-image` | Matrix of images | Per-target build/scan/attest and digest outputs |
| `negative-*` | Deliberately broken inputs | Each blocking gate fails for the right reason |

Negative fixtures cover: leaked secret, out-of-sync lockfile, floating tag,
`:latest`, unexempted HIGH/CRITICAL CVE, and invalid/expired VEX statement.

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
`./bin/mise run ci:local` for a Docker run. CodeQL, attestation, publish, and
platform self-release remain GitHub-only. See
[`docs/local-workflow-testing.md`](local-workflow-testing.md) and ADR-0008.

Related ADRs: 0001, 0002, 0005, 0006, 0008, 0009.
