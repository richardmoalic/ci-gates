# fix/self-test-harness-review — task list

## Scope

Fix the `review-nemotron` findings on commit `8fe0085`:

- match consumer verification jobs with GitHub's reusable-workflow caller
  prefix (`verify / verify`), without matching `ci / verify / verify`;
- avoid exporting `GH_TOKEN` to every child process; scope it to `gh` calls;
- make workflow-run polling failures produce explicit diagnostics and still
  clean up ephemeral branches and PRs.

## Tasks

- [x] Fix consumer verification job-name matching and regression tests.
- [x] Scope `GH_TOKEN` to a `gh_run` helper.
- [x] Add explicit polling error handling and a cleanup regression test.
- [x] Document the job-name prefix trap.
- [ ] Run script tests and lints; commit, push, open PR, and merge after checks.

## Checks

- `./bin/mise run test:scripts`: 203/203 tests passed.
- `./bin/mise run lint:shellcheck -- scripts/self-test.sh scripts/self-test-assert.sh`: passed.
- `./bin/mise run lint:shfmt -- ...`: passed.
- Remaining: workflow and repository lints, signed commit, PR checks.

## History snapshot

- Base: `8fe0085` (`feat: add live fixture self-test harness (#19)`).
- Branch: `fix/self-test-harness-review`.
- `review-nemotron` findings: 1 major (consumer-verify job-name matching),
  3 minors (planned fixture special cases intentionally retained, `GH_TOKEN`
  export, polling error handling).
