# chore/github-hygiene — task list

## Scope

Repository hygiene prerequisites for the platform: PR template, CodeQL,
Renovate, self-CI, and the local git-hygiene tools. This branch does not add the
reusable consumer pipeline or the gate scripts (`pin-lint`, `lock-check`,
`run-manifest`); those remain M1/M2 work.

## Tasks

- [x] Add `.github/pull_request_template.md`
- [x] Add self-CI workflow (`.github/workflows/ci.yml`)
- [x] Add CodeQL workflow and local config
- [x] Add Renovate config for mise and GitHub Actions
- [x] Add `cocogitto` and `lefthook` to the baseline manifest
- [x] Regenerate `mise.lock`
- [x] Run local checks (`lock --check`, spelling, YAML, actionlint)
- [x] Push branch and open PR: https://github.com/richardmoalic/ci-gates/pull/2
- [x] Add exact workflow check names (`quality`, `CodeQL`) to the remote ruleset after first run

## History snapshot

- Base: `main` at `340e917` (`chore: bootstrap ci-gates configuration and documentation (#1)`)
- Branch: `chore/github-hygiene`
- Remote checks: `quality` and `CodeQL` pass; both are required in the `main` ruleset.
- Status: ready for review and squash merge.
