# feat/secret-scan-gate — task list

## Scope

Pilot the single-source check pattern with the secret-scan gate:

- Add `scripts/secret-scan.sh`, a thin gitleaks wrapper for staged and history
  scans.
- Add `mise run secret-scan` as the canonical command.
- Delegate the `lefthook` pre-commit hook to the same task with `--staged`.
- Run the same task in self-CI: full history on pushes, PR commit range on pull
  requests.
- Add positive/negative bats coverage and update docs.

Out of scope: `pipeline.yml`, stage workflows, and migrating the remaining
lefthook commands to mise tasks.

## Tasks

- [x] Create branch from `main`
- [x] Implement `scripts/secret-scan.sh`
- [x] Add staged, history, argument, exit-code, and missing-tool tests
- [x] Add `secret-scan` mise task and lefthook delegation
- [x] Add self-CI secret-scan step with PR-range/full-history selection
- [x] Update architecture, testing, traps, and AGENTS docs
- [x] Run full local checks
- [x] Commit, push, and open PR

## Checks

Passing locally:

- `typos`, `yamlfmt -lint`, `actionlint`, `taplo fmt --check`
- `mise lock --check`
- `shellcheck`; `shfmt -d` on the gate scripts and test helpers (the generated
  `bin/mise` wrapper keeps its upstream formatting)
- `bats tests/scripts` (30 tests)
- `pin-lint`, `remote-exec-lint`, `secret-scan`, `run-manifest`
- `secret-scan --staged`
- `git diff --check`

## Follow-ups

- Migrate the remaining `lefthook` checks to canonical mise tasks.
- Add the secret-scan stage workflow when `pipeline.yml` lands.
- Add an end-to-end negative fixture consumer with a leaked secret.

## History snapshot

- Base: `main` at `5a39a33` (`feat: add pipeline quality gates (#6)`)
- Branch: `feat/secret-scan-gate`
- Commit: `4515cb9` (`feat: add secret scan gate`)
- PR: [#7](https://github.com/richardmoalic/ci-gates/pull/7)
- Local verification: all checks above pass; staged and full-history secret scans
  report no leaks.
- Remote checks: `quality` and `CodeQL` pass.
- Status: awaiting review and merge.
