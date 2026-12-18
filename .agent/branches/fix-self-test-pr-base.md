# fix/self-test-pr-base — task list

## Scope

Fix the live self-test pull-request trigger path and correct the fixture
credential documentation discovered during the first configured live run.

- Base PR-triggered ephemeral branches on freshly fetched metadata `main` and
  overlay the fixture root without deleting metadata-only files, so the PR
  merge ref stays conflict-free and GitHub runs the fixture workflow.
- Add a bats regression proving the PR commit is parented on `main` and preserves
  metadata-only files while overlaying the fixture root.
- Correct `CI_GATES_FIXTURES_TOKEN` scope to `contents: write`,
  `pull_requests: write`, `actions: write`, and `workflows: write` (plus
  metadata read) in onboarding and ADR-0014, with an amendment note.
- Document the PR-conflict trap.

## Tasks

- [x] Fix `scripts/self-test.sh` PR worktree staging and add regression test.
- [x] Update token-scope docs and trap list.
- [x] Run script tests, shellcheck, shfmt, typos, workflow lints.
- [x] Commit signed, push branch, and run targeted live self-test (PR run
      `50326032849` passed all ten fixtures).
- [x] Open PR #26, pass checks, merge at `01abab3`.

## Checks

- `./bin/mise run test:scripts`
- `./bin/mise run lint:shellcheck`
- `./bin/mise run lint:shfmt`
- `./bin/mise run lint:typos`
- `./bin/mise run lint:actionlint -- .github/workflows/*.yml`
- `git diff --check`

## History snapshot

- Base: `main` at `abf3ed50aebaf461e284990dde39a05968ff6a66`.
- Failed live self-test run `50311883610`: `negative-cve` dispatch passed
  assertions; `app` PR #41 was `CONFLICTING` at `7bef8d2` and produced no
  `pull_request` run.
- Merged as `01abab37609d4263ccfd7278e4619d88f4bb7d78` with all ten fixtures
  passing in PR run `50326032849` at `5fb296e`.
- Post-release self-test run `50334194461` on `v1.0.0` also passed all ten
  fixtures after transient failure `50330926188`.
