# feat/pipeline-quality-secret-scan — task list

## Scope

Add the reusable consumer entry point and the first two stages:

- `pipeline.yml` — fixed stage entry point, starting with `quality` and
  `secret-scan`.
- `quality.yml` — checkout consumer and platform code, install locked tools,
  validate the contract/lockfile/pins/remote execution/commit messages, and run
  the optional consumer lint task.
- `secret-scan.yml` — full-history scan on pushes and PR commit-range scan on
  pull requests.
- Shared `scripts/commit-lint.sh` so self-CI and the quality stage use one
  commit-message validator.
- `pin-lint` support for `$/` self-references and a narrow actionlint exception
  while actionlint does not recognize the new self-reference syntax.

Out of scope: `build`, `scan`, `attest`, `verify`, `publish`, fixture consumers,
and platform release automation.

## Tasks

- [x] Create branch from `main`
- [x] Add `pipeline.yml`, `quality.yml`, and `secret-scan.yml`
- [x] Add `scripts/commit-lint.sh` with range/HEAD handling and bats coverage
- [x] Reuse the commit-lint script from self-CI
- [x] Allow `$/` self-references in `pin-lint` and add tests
- [x] Add narrow `.github/actionlint.yaml` compatibility ignores
- [x] Update onboarding, architecture, testing, traps, and AGENTS docs
- [x] Run full local checks
- [x] Commit, push, and open PR

## Checks

Passing locally:

- `bats tests/scripts` (38 tests)
- `actionlint`, `yamlfmt -lint`, `taplo fmt --check`, `typos`
- `mise lock --check`
- `pin-lint`, `remote-exec-lint`
- `shellcheck`, `shfmt -d`
- full-history `secret-scan`
- `run-manifest`
- `git diff --check`

Not yet exercised: fixture-consumer end-to-end runs. The stage workflows are
statically validated only; GitHub reusable-workflow behavior is verified by the
PR checks, not by local `act`.

## Follow-ups

- Add the generic `build` stage and its consumer inputs.
- Add `scan`, `attest`, `verify`, and `publish` stages.
- Add fixture consumer E2E and negative gate tests.

## History snapshot

- Base: `main` at `cc1d128` (`chore: delegate lefthook checks to mise tasks (#8)`)
- Branch: `feat/pipeline-quality-secret-scan`
- Commit: `65e0d0c` (`feat: add quality and secret-scan pipeline stages`)
- Additional commits: bats failure output and a commit-lint portability fix for
  runners without a global git identity.
- PR: [#9](https://github.com/richardmoalic/ci-gates/pull/9)
- Local verification: all checks above pass; staged and full-history secret
  scans report no leaks.
- Status: awaiting required checks and review.
