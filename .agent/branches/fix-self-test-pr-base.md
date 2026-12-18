# fix/self-test-pr-base — task list

## Scope

Fix the live self-test pull-request trigger path and correct the fixture
credential documentation discovered during the first configured live run.

- Base PR-triggered ephemeral branches on metadata `main` and replace the tree
  with the fixture root, so the PR merge ref is conflict-free and GitHub runs
  the fixture workflow.
- Add a bats regression proving the PR commit is parented on `main` and removes
  metadata-only files while retaining the fixture root.
- Correct `CI_GATES_FIXTURES_TOKEN` scope to `contents: write`,
  `pull_requests: write`, `actions: write`, and `workflows: write` (plus
  metadata read) in onboarding and ADR-0014, with an amendment note.
- Document the PR-conflict trap.

## Tasks

- [x] Fix `scripts/self-test.sh` PR worktree staging and add regression test.
- [x] Update token-scope docs and trap list.
- [ ] Run script tests, shellcheck, shfmt, typos, workflow lints.
- [ ] Commit signed, push branch, and run targeted live self-test.
- [ ] Open PR, pass checks, merge.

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
