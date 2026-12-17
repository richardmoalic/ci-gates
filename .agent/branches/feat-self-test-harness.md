# feat/self-test-harness — task list

## Scope

Implement the `ci-gates` live fixture self-test harness described by ADR-0014
and `docs/testing.md`:

- read the fixture manifest from the public `ci-gates-fixtures` repository;
- create SHA-pinned ephemeral fixture branches for the candidate platform
  commit, rewriting the baseline include and reusable workflow pins;
- run non-container fixtures through a pull request so `BASE_SHA..HEAD_SHA`
  scanning and commit lint are exercised;
- run container fixtures that publish through unique protected E2E tags;
- assert exact per-job conclusions, consumer verification outcome, and
  artifacts from `fixtures.json`;
- clean up ephemeral branches and pull requests, and retain write-once E2E tags;
- keep fork PRs and missing fixture credentials from pretending a live test ran.

## Tasks

- [x] Add `scripts/self-test.sh` orchestration and `scripts/self-test-assert.sh`.
- [x] Add table-driven bats tests with positive and negative run fixtures.
- [x] Add `.github/workflows/self-test.yml` with least privilege and optional
      credential handling.
- [x] Add the `self-test` mise task and update testing/architecture/onboarding
      docs plus the trap list.
- [ ] Run script tests and lints, commit signed, push, open PR, merge after
      checks.

## Checks

- `./bin/mise run test:scripts`
- `./bin/mise run lint:shellcheck`
- `./bin/mise run lint:shfmt`
- `./bin/mise run lint:actionlint -- .github/workflows/*.yml`
- `./bin/mise run lint:yamlfmt -- .github lefthook.yaml`
- `./bin/mise run lint:typos`
- `./bin/mise run pin-lint`
- `./bin/mise run remote-exec-lint`
- `./bin/mise run secret-scan`
- `git diff --check`

## History snapshot

- Base: `main` at `c23a0b115f1f9169cf5171ec216be03e08eeda07`.
- Branch: `feat/self-test-harness`.
- Fixture repository live branches: `app` and `single-image`, both bootstrap
  fixtures pinned to `c23a0b1`.
