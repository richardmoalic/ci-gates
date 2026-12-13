# feat/pipeline-quality-gates — task list

## Scope

First pipeline implementation increment: quality gates that the reusable
pipeline will call.

- `pin-lint`: actions, images, `:latest`, and `releases/latest`.
- `remote-exec-lint`: reject unverified `curl`/`wget` shell execution.
- `contract-check`: required `ci:build`/`ci:test`, optional capability outputs.
- `run-manifest`: deterministic `ci-tools.json` inventory.
- Unit tests and self-CI wiring.

Out of scope for this branch: `pipeline.yml`, stage workflows, fixtures, and
platform self-release.

## Tasks

- [x] Create branch from `main`
- [x] Implement `scripts/pin-lint.sh` and tests
- [x] Implement `scripts/remote-exec-lint.sh` and tests
- [x] Implement `scripts/contract-check.sh` and tests
- [x] Implement `scripts/run-manifest.sh` and tests
- [x] Add mise tasks and self-CI quality steps
- [x] Update architecture/onboarding/testing/traps docs
- [x] Run full local checks
- [x] Commit, push, and open PR

## Checks

Passing locally:

- `typos`, `yamlfmt -lint`, `actionlint`, `taplo fmt --check`
- `mise lock --check`
- `shellcheck`, `shfmt -d`
- `bats tests/scripts` (23 tests)
- `pin-lint`, `remote-exec-lint`, `run-manifest`
- `git diff --check`

## Follow-ups

- `pipeline.yml` and stage workflows.
- Stage workflows need the platform scripts from a `ci-gates` checkout at the
  pinned ref; consumer repositories do not copy them.
- Fixture consumers and negative end-to-end tests.
- Platform self-release remains separate.

## History snapshot

- Base: `main` at `654b5da` (`docs: realign architecture and consumer contract (#5)`)
- Branch: `feat/pipeline-quality-gates`
- Commit: `042296a` (`feat: add pipeline quality gates`)
- PR: #6 — open, `quality` and `CodeQL` passing.
- Status: awaiting review and merge; next increment is `pipeline.yml`/stage workflows.
