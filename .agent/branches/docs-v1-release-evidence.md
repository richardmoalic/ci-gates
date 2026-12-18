# docs/v1-release-evidence — task list

## Scope

Record the signed `v1.0.0` release, live self-test evidence, and fixture
promotion in platform documentation and delivery checklists.

## Tasks

- [x] Verify release workflow `50330835296`, signed tags `v1.0.0`/`v1`, and
      GitHub release.
- [x] Verify post-release self-test replacement run `50334194461` after
      transient failure `50330926188`.
- [x] Verify fixture branches promoted via PRs #63–#72 and metadata PR #73
      marking all fixtures `active`.
- [x] Update testing, architecture, onboarding, release, and delivery docs.
- [ ] Run local docs checks, commit signed, push branch, pass PR checks and
      self-test, merge.

## Checks

- `./bin/mise run test:scripts`
- `./bin/mise run lint:typos`
- `./bin/mise run lint:actionlint -- .github/workflows/*.yml`
- `./bin/mise run lint:yamlfmt -- .github lefthook.yaml`
- `./bin/mise run pin-lint`
- `./bin/mise run remote-exec-lint`
- `git diff --check`

## History snapshot

- Base: `main` at `01abab37609d4263ccfd7278e4619d88f4bb7d78` (released
  `v1.0.0`).
- Platform PR self-test `50326032849` at `5fb296e`: all ten fixtures passed.
- Post-release self-test `50334194461` on `v1.0.0`: all ten fixtures passed.
- Fixture promotion PRs #63–#72 plus metadata activation PR #73.
