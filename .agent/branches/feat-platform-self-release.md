# feat/platform-self-release — task list

## Scope

Implement the platform-only self-release required by ADR-0009:

- manual `workflow_dispatch` workflow on `main`;
- `scripts/release-platform.sh` creating SSH-signed annotated `vX.Y.Z` and
  moving `vX` tags, atomic push with major-tag lease, Conventional Commit
  changelog via `cog`, and `gh release create`;
- explicit post-release `self-test.yml` dispatch on the new tag because
  `GITHUB_TOKEN` tag pushes do not trigger push workflows;
- unit tests, workflow permission tests, and release documentation.

## Tasks

- [x] Add `scripts/release-platform.sh` and `.github/workflows/release.yml`.
- [x] Add `tests/scripts/release-platform.bats` positive/negative coverage.
- [x] Add release workflow permission assertions.
- [x] Document workflow, secret setup, verification, traps, and status.
- [x] Run full script tests and lints; commit, push, open PR, and merge after checks.

## Checks

- `./bin/mise run test:scripts`: 215/215 passed.
- `shellcheck` on `scripts/release-platform.sh` and shebang-discovered shell scripts: passed.
- `shfmt -d` on changed shell/bats files: passed.
- `actionlint`, `yamlfmt`, `typos`, `pin-lint`, `remote-exec-lint`, `secret-scan`, `lock-check`, `git diff --check`: passed.

## History snapshot

- Base: `1c9fe7a` (`fix: harden self-test harness review findings (#20)`).
- Branch: `feat/platform-self-release`.
- Required secret `PLATFORM_TAG_SIGNING_KEY` is not configured in the
  repository yet; no `v1.0.0` tag exists.
