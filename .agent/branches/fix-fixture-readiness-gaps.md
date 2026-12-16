# fix/fixture-readiness-gaps — task list

## Scope

Close the platform and documentation gaps identified before scaffolding the
separate `ci-gates-fixtures` repository:

- Enforce `@sha256` base-image pinning in tracked `Dockerfile*` files and
  pinned refs in `mise.toml` remote `include` entries via `scripts/pin-lint.sh`.
- Prevent comment-only `ci.toml` matches in `scripts/contract-check.sh`.
- Scope `pipeline.yml` concurrency keys by `image_name` and `image_target` so
  caller-side matrix runs do not cancel each other, while documenting remaining
  `multi-image` artifact isolation as a separate increment.
- Document external consumer `mise.toml` baseline `include` syntax, fixture E2E
  and self-test architecture (ADR-0014), and fixture testing traps.

## Tasks

- [x] Extend `scripts/pin-lint.sh` and `tests/scripts/pin-lint.bats` for
      `Dockerfile*` `FROM` base images and `mise.toml` remote includes.
- [x] Harden `scripts/contract-check.sh` and `tests/scripts/contract-check.bats`
      against commented `ci.toml` lines.
- [x] Scope `.github/workflows/pipeline.yml` `concurrency.group` by
      `image_name` and `image_target`.
- [x] Add ADR-0014 and update `.agent/decisions/README.md` and `AGENTS.md`.
- [x] Update `docs/onboarding.md`, `docs/testing.md`, `docs/architecture.md`,
      and `docs/technical-traps.md`.
- [x] Run `test:scripts`, `shellcheck`, `shfmt`, `actionlint`, `yamlfmt`,
      `typos`, `pin-lint`, `remote-exec-lint`, `secret-scan`, and `commit-lint`.

## Checks

- `./bin/mise run test:scripts`: 173/173 tests passed.
- `./bin/mise lock --check`, `pin-lint`, `remote-exec-lint`, `secret-scan`:
  passed.
- `lint:typos`, `lint:yamlfmt`, `lint:actionlint`, `lint:shellcheck`,
  `lint:shfmt`, `git diff --check`: passed.

## History snapshot

- Base: `8b4f69a` (`feat: add independent consumer verification workflow (#14)`).
- Branch: `fix/fixture-readiness-gaps`.
- Working tree: 9 modified files, 2 new files (ADR-0014, branch task list); no
  tool or lockfile changes.
