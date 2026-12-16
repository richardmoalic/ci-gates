# fix/noncontainer-permission-profile — task list

## Scope

Fix the non-container consumer permission startup failure found by the
`ci-gates-fixtures` `app` fixture (ADR-0015):

- Add `pipeline-noncontainer.yml` with `quality`, `secret-scan`, `build`, and
  `scan` only; no image, attest, verify, or publish jobs.
- Add `scan-noncontainer.yml` with only `actions: read`, `contents: read`, and
  `security-events: write` (no `packages: read`).
- Keep `pipeline.yml` as the full container pipeline and preserve all existing
  container inputs/outputs.
- Add workflow permission regression tests and update ADRs/docs/traps.

## Tasks

- [x] Add `.github/workflows/pipeline-noncontainer.yml`.
- [x] Add `.github/workflows/scan-noncontainer.yml`.
- [x] Update `.github/actionlint.yaml` scoped ignores for the new workflows.
- [x] Add `tests/scripts/workflow-permissions.bats` regression tests.
- [x] Add ADR-0015, amend ADR-0001, update ADR index, onboarding, architecture,
      security, testing, delivery, PRD, AGENTS, and technical traps.
- [x] Run `test:scripts`, `lint:actionlint`, `lint:typos`, and `lint:yamlfmt`.

## History snapshot

- Base: `41a1e90` (`fix: lint pull request head commits in quality stage (#16)`).
- Branch: `fix/noncontainer-permission-profile`.
- Observed in `ci-gates-fixtures` PR #7: `app` fixture startup failure with
  minimal permissions; single-image fixture passed full PR pipeline.
