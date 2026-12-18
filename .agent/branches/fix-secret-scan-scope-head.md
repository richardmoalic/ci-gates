# fix/secret-scan-scope-head — task list

## Scope

Stop bare `gitleaks git` history scans from walking every ref in the
`ci-gates-fixtures` clone. A synthetic secret on `negative-secret` made
`secret-scan` fail on unrelated branches and tags even though their checked-out
histories were clean.

## Tasks

- [x] Default `scripts/secret-scan.sh` to `--log-opts=HEAD` when no staged or
      explicit range scope is supplied.
- [x] Preserve explicit PR `--log-opts=<base>..<head>` and local `--staged`
      behavior.
- [x] Add bats coverage for the default scope, explicit ranges, and staged mode
      (`tests/scripts/secret-scan.bats`, 8 tests).
- [x] Update security, testing, and technical-trap docs (trap #41).
- [x] Run script tests, shellcheck, typos; commit signed, open PR #23, wait for
      checks, merge at `bb3bdef4ba96c8da9f72c3ea0baa3f86a5ff5db8`.
- [x] Repin canonical fixture branches in `ci-gates-fixtures` to `bb3bdef4` and
      verify live branch and protected-tag runs.

## Checks

- `./bin/mise run test:scripts` — 8 `secret-scan.bats` tests passed
- `./bin/mise run lint:shellcheck`
- `./bin/mise run lint:shfmt`
- `./bin/mise run lint:typos`
- `git diff --check`

## History snapshot

- Base: `main` at `1b9145e5687b7931431e3acb8035e4167cc22a8a`.
- Branch: `fix/secret-scan-scope-head`.
- Claim: `bb3bdef4ba96c8da9f72c3ea0baa3f86a5ff5db8` (PR #23, squash merged).
- Observed in `ci-gates-fixtures`: `positive-vex` and other branches failed
  `ci / secret-scan / secret-scan` after the synthetic `negative-secret` fixture
  landed; branch pushes now scan only `HEAD` history while PR runs keep
  `BASE_SHA..HEAD_SHA`.
