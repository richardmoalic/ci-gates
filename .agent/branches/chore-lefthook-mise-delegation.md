# chore/lefthook-mise-delegation — task list

## Scope

Finish the single-source check pattern started by the secret-scan gate:

- Add canonical mise tasks for every remaining lefthook check.
- Make lefthook only route git events to those tasks.
- Point self-CI at the same tasks where the checks already run in CI.
- Add a config test that rejects raw tool commands in lefthook.

Out of scope: `pipeline.yml`, stage workflows, and behavior changes to the
underlying tools.

## Tasks

- [x] Create branch from `main`
- [x] Add mise tasks for hadolint, shellcheck, shfmt, yamlfmt, typos,
      actionlint, and commit-message linting
- [x] Delegate every lefthook command to `./bin/mise run`
- [x] Reuse the tasks from self-CI where applicable
- [x] Add a lefthook delegation test
- [x] Update architecture/testing docs and AGENTS if needed
- [x] Run full local checks
- [ ] Commit, push, and open PR

## Checks

Passing locally:

- `typos`, `yamlfmt -lint`, `actionlint`, `taplo fmt --check`
- `mise lock --check`
- `shellcheck`, `shfmt -d` through the new tasks
- `bats tests/scripts` (31 tests)
- `pin-lint`, `remote-exec-lint`, `secret-scan`, `run-manifest`
- `git diff --check`

## Follow-ups

- Add `pipeline.yml` and the modular stage workflows.
- Add fixture consumers and negative end-to-end gates.
