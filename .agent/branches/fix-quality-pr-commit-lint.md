# fix/quality-pr-commit-lint — task list

## Scope

Fix the reusable `quality` stage on pull requests:

- Check out the PR head commit instead of GitHub's synthetic merge commit so
  every quality gate evaluates the PR content.
- Pass `HEAD_SHA` to `commit-lint.sh` for an explicit `base..head` range.
- Add a regression test covering a merge commit at `HEAD` while `HEAD_SHA`
  points at the real PR commit.

## Tasks

- [x] Update `.github/workflows/quality.yml` checkout and commit-lint env.
- [x] Add `tests/scripts/commit-lint.bats` regression test.
- [x] Document the trap in `docs/technical-traps.md`.
- [x] Run `test:scripts`, `lint:actionlint`, `lint:typos`, and `git diff --check`.

## Checks

- `./bin/mise run test:scripts`: 174/174 tests passed.
- `lint:actionlint`, `lint:typos`, `git diff --check`: passed.

## History snapshot

- Base: `4caf029` (`fix: close fixture consumer readiness gaps and document ADR-0014 (#15)`).
- Branch: `fix/quality-pr-commit-lint`.
- Observed in `ci-gates-fixtures` PR #6: quality failed on commit-lint parsing
  the synthetic merge commit.
