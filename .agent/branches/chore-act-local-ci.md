# chore/act-local-ci — task list

## Scope

Local-only workflow runner support: ADR-0008, `act` in the root manifest,
digest-pinned runner image, mise tasks, and operator documentation. This branch
does not change required checks, CodeQL, attestation, release, or publish.

## Tasks

- [x] Add ADR-0008 for local workflow testing with act
- [x] Add `act` to the root `mise.toml` (not the shared baseline)
- [x] Regenerate `mise.lock`
- [x] Add `ci:local:list`, `ci:local:dry`, and `ci:local` tasks
- [x] Add digest-pinned `.actrc`
- [x] Add `docs/local-workflow-testing.md` and update testing/traps docs
- [x] Run `act -n` dry run and an actual local quality run
- [x] Run `mise lock --check`, spelling, YAML, and actionlint checks
- [x] Push branch and open PR: https://github.com/richardmoalic/ci-gates/pull/3

## History snapshot

- Base: `main` at `548d174` (`ci: add repository hygiene workflows and tooling (#2)`)
- Branch: `chore/act-local-ci`
- Local verification: `ci:local:list` and `ci:local:dry` pass; `ci:local` passes with the project-local act mise cache.
- Remote checks: `quality` and `CodeQL` pass.
- Status: ready for review and squash merge.
