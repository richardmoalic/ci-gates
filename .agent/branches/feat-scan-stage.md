# feat/scan-stage — task list

## Scope

Add the reusable consumer `scan` stage after build/image:

- `scan.yml` generates SPDX and CycloneDX SBOMs, runs a Trivy vulnerability
  gate with the default `high,critical` / `--ignore-unfixed` policy, validates
  Git-tracked OpenVEX exemptions, converts results to SARIF, and uploads
  artifacts.
- Container targets use the immutable `image_ref@image_digest`; non-container
  targets scan the generated CycloneDX SBOM for the repository or the path
  printed by optional `ci:scan-target`.
- Optional OSV advisory scan is non-blocking and never changes the verdict.
- `scripts/scan.sh` owns target validation, SBOM, VEX policy validation, gate
  verdicts, outputs, and summary; unit tests use fake scanners.
- Consumer inputs/outputs, pipeline wiring, actionlint compatibility ignores,
  and onboarding/architecture/testing/traps/AGENTS updates.

Out of scope: `attest`, `verify`, `publish`, multi-image/matrix scan, real
fixture-consumer E2E, and post-v1 VEX formats/tooling.

## Decisions

- Keep one primary vulnerability verdict tool: Trivy. Syft supplies the dual
  SBOMs; OSV is advisory-only with a distinct data source.
- Scan container images by registry digest, never by mutable tag. Authenticate
  private GHCR pulls with `github.token` through `--password-stdin` and a
  temporary `DOCKER_CONFIG`; unset the token before consumer tasks.
- Gate the generated CycloneDX SBOM for non-container targets and the image
  digest for containers.
- Disable Trivy ignore files and scanner config discovery. Scanners run from a
  temporary working directory with an explicit empty Syft config and
  `--config ""` for Trivy, so `.syft.yaml`, `.trivy.yaml`, and `.trivyignore`
  cannot alter components, severity, or exemptions.
- Accept committed OpenVEX only in v1. The document must be present in `HEAD`,
  match the working tree, and have an RFC3339 UTC timestamp no older than
  `vex_max_age_days` (default 365, maximum 36500). `not_affected` requires a
  justification. Trivy applies matching and fixed-version semantics.
- Default gate is `high,critical` plus `--ignore-unfixed`, configurable through
  pipeline inputs. The script still fails on unexempted blocking findings.
- Upload SARIF from same-repository runs. Fork pull requests cannot receive
  `security-events: write`; their SARIF remains in the run artifact and the
  limitation is documented.
- Copy the scan script to `RUNNER_TEMP` and remove the platform checkout before
  scanning so platform files never enter the SBOM or vulnerability report.
- Upload `scan-results` with bounded retention; overwrite on workflow rerun.

## Tasks

- [x] Create branch from `main`
- [x] Add `scan.yml` and pipeline wiring/outputs
- [x] Add `scripts/scan.sh` with target resolution, SBOM, VEX, vuln gate, SARIF,
      advisory scan, outputs, and summary
- [x] Add `scan.bats` positive/negative coverage with fake scanners
- [x] Update actionlint ignores and pin policy
- [x] Update onboarding, architecture, security, testing, traps, AGENTS, and
      branch plan
- [x] Run full local checks
- [x] Commit, push, and open PR #11

## Checks

Passing locally:

- `./bin/mise run test:scripts` (all scan, gate, and existing script tests)
- `./bin/mise exec -- bats --print-output-on-failure tests/scripts/scan.bats`
- `./bin/mise run lint:actionlint -- .github/workflows/*.yml`
- `./bin/mise run lint:yamlfmt -- .github docs`
- `./bin/mise run lint:typos`
- `./bin/mise run pin-lint`
- `./bin/mise run remote-exec-lint`
- `./bin/mise lock --check`
- Exact CI shellcheck discovery plus `shellcheck scripts/scan.sh`
- `shfmt -d scripts/scan.sh tests/scripts/scan.bats`
- `bash scripts/run-manifest.sh`
- `bash scripts/commit-lint.sh .`
- `./bin/mise run secret-scan`
- `git diff --check`
- Real Syft with an explicit empty config from a temporary scanner workdir
- Real `trivy convert --config "" --format sarif` on a minimal valid report

Not yet exercised: fixture-consumer E2E, real GHCR image pull/scan, live
Trivy DB scan, SARIF upload on GitHub, and arm64 reproducibility.

## Follow-ups

- Add `attest`, `verify`, and `publish`.
- Add fixture consumer E2E and negative CVE/VEX fixtures.
- Add multi-image/matrix scan artifacts and categories.
- Revisit SARIF publishing for fork pull requests.
- Add integration coverage for private GHCR auth and live Trivy VEX matching.

## History snapshot

Snapshot: 2026-12-14, after opening PR #11.

- Base: `a3cf9fb feat: add build stage and optional image build (#10)`
- Implementation commit: `c426123 feat: add SBOM, vulnerability, and VEX scan stage`
- Diff vs `main`: 14 files changed, 1657 insertions(+), 40 deletions(-)
- Status vs `main` at snapshot: 1 ahead, 0 behind; branch pushed and PR #11
  open against `main`.
- This planning update records the PR and adds this history cache; it does not
  change scan behavior.
- Required checks: `quality` and `CodeQL` passed on PR #11; merge state is
  `CLEAN`.

### PR #11 state

- URL: https://github.com/richardmoalic/ci-gates/pull/11
- Title: `feat: add SBOM, vulnerability, and VEX scan stage`
- Base: `main`; head: `feat/scan-stage`
- Local validation: full 79-test script suite, targeted 29 scan cases, and all
  static/pin/secret checks listed above.
- GitHub checks at `0ad78e9`: `quality` passed, `CodeQL` passed, merge state
  `CLEAN`.
- Remaining review focus: real consumer E2E, live Trivy DB/VEX matching, GHCR
  pull, SARIF upload, and arm64 reproducibility.
