# fix/syft-exclude-patterns — task list

## Scope

Fix source scan SBOM generation found by the `ci-gates-fixtures` `app` fixture
using `pipeline-noncontainer.yml`: Syft 1.57 rejects exclusion patterns that do
not start with `./`, `*/`, or `**/`.

## Tasks

- [x] Change path-scan excludes in `scripts/scan.sh` to `**/.git/**` and
      `**/.ci-gates/**`.
- [x] Assert both valid patterns in `tests/scripts/scan.bats`.
- [x] Record technical trap #37.
- [ ] Run tests and lints, commit signed, push, open PR, merge after checks.
- [ ] Repin/re-run the `ci-gates-fixtures` `app` fixture against the fix.

## Checks

- `./bin/mise run test:scripts`
- `./bin/mise run lint:shellcheck`
- `./bin/mise run lint:shfmt`
- `./bin/mise run lint:typos`
- `git diff --check`

## History snapshot

- Base: `ffb97167611b7611df041b8d28feb43cf1cece5f` (main after ADR-0015 split).
- Branch: `fix/syft-exclude-patterns`.
- Observed in `ci-gates-fixtures` PR #7 run `49829798864`: quality,
  secret-scan, and build passed; scan failed at Syft SBOM generation.
