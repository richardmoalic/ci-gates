# ci/shellcheck-gate — task list

## Scope

Add a shellcheck gate before introducing repository shell scripts. The gate
discovers tracked shell files by shebang so extensionless wrappers such as
`bin/mise` are covered. Also fix the existing `SC2088` warning in the wrapper.

## Tasks

- [x] Create branch from `main`
- [x] Fix `bin/mise` line 11 (`"~/"*` → `"~"/*`) to clear `SC2088`
- [x] Add a shebang-based shellcheck step to the quality workflow
- [x] Cover future `scripts/` files without relying on `.sh` extensions
- [x] Document the static shell-lint layer and extensionless discovery
- [x] Verify an extensionless fixture with a real warning is rejected
- [x] Run the quality workflow locally with `ci:local`
- [x] Push and open PR: https://github.com/richardmoalic/ci-gates/pull/4

## History snapshot

- Base: `main` at `938b4b3` (`feat: add local act workflow testing (#3)`)
- Branch: `ci/shellcheck-gate`
- Local verification: `ci:local` passes, including the new shellcheck step.
- Remote checks: `quality` and `CodeQL` pass.
- Status: ready for review and squash merge.
