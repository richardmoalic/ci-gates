# feat/build-stage — task list

## Scope

Add the generic consumer `build` stage after `quality` and `secret-scan`:

- `build.yml` runs `ci:build` and `ci:test` in a contents-read job.
- `image.yml` is called only when `image_name` is set; its isolated
  `packages: write` job pushes `ghcr.io/<owner>/<image_name>:sha-<short>` and
  outputs the registry digest.
- Non-container consumers omit the image call entirely and do not grant
  `packages: write`.
- `scripts/build-image.sh` with Docker/crane, stdin token login, image-path and
  platform validation, and unit tests using fake binaries.
- Consumer inputs, outputs, actionlint ignores, and onboarding/architecture/
  testing/traps/AGENTS updates.

Out of scope: multi-image/matrix builds, multi-platform images, `scan`,
`attest`, `verify`, `publish`, fixture consumers, and platform release
automation.

## Decisions

- Keep canonical `ci:build` and `ci:test`; do not add task-name overrides in
  this increment. ADR-0002 keeps language/topology differences in consumer
  tasks, not platform inputs.
- Use the runner-provided Docker Engine with `docker build` for a single
  platform. Buildx is not added to the baseline until multi-platform support is
  implemented.
- Split the stage into `build.yml` (contents read) and `image.yml` (packages
  write) so registry credentials are not granted to test-running code. The
  pipeline calls `image.yml` conditionally so non-container consumers never
  request registry permissions.
- The image job does not run consumer tasks because it holds `packages: write`.
  Dockerfiles must be self-contained so untrusted build logic cannot tamper with
  the privileged step. The platform checkout is moved to `RUNNER_TEMP` and
  removed before the build to keep it out of the context.
- Reject `image_context` or `dockerfile` paths outside the repository.
- Image builds push on every event, including same-repository PRs. Fork PRs
  fail early with an actionable limitation because their token cannot push.

## Tasks

- [x] Create branch from `main`
- [x] Add `build.yml` with contract validation, `ci:build`, and `ci:test`
- [x] Add optional `image.yml` GHCR image workflow and digest outputs
- [x] Add `scripts/build-image.sh` with validation and redacted credential flow
- [x] Wire `build` and conditional `image` into `pipeline.yml` and expose outputs
- [x] Extend actionlint compatibility ignores
- [x] Add `build-image.bats` positive and negative coverage
- [x] Update onboarding, architecture, testing, traps, and AGENTS docs
- [x] Run full local checks
- [ ] Commit, push, and open PR

## Checks

Passing locally:

- `bats tests/scripts` (50 tests)
- `actionlint`, `yamlfmt -lint`, `taplo fmt --check`, `typos`
- `mise lock --check`
- `pin-lint`, `remote-exec-lint`
- `shellcheck`, `shfmt -d`
- full-history `secret-scan`
- `run-manifest`
- `git diff --check`

Not yet exercised: fixture-consumer E2E, real GHCR push, and reusable-workflow
output behavior on GitHub. The stage is statically validated only.

## Follow-ups

- Add `scan`, `attest`, `verify`, and `publish`.
- Add fixture consumer E2E and negative gate tests.
- Add multi-image/matrix and multi-platform build support.
- Revisit a no-push PR image path for fork PRs if consumer demand requires it.

## History snapshot

- Base: `main` at `fc95b81` (`feat: add quality and secret-scan pipeline stages (#9)`)
- Branch: `feat/build-stage`
- Status: implementation complete; local checks pass; commit/PR pending.
