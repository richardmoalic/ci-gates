# feat/consumer-verification — task list

## Scope

Complete the M3 consumer trust path:

- Add a reusable, read-only consumer verification workflow
  (`.github/workflows/consumer-verify.yml`) that verifies a released GHCR digest
  against an explicit consumer trust policy.
- Extend `scripts/verify.sh` to accept explicit expected source and builder
  claims, an optional release tag, and a consumer verification mode while
  preserving the in-run smoke-check defaults.
- Add a consumer verification and trust-policy guide.
- Add unit tests, actionlint ignores, an ADR, and documentation updates.
- Keep live Sigstore/Fulcio/Rekor verification, GHCR signature reads, and
  protected-tag promotion as release E2E work.

## Tasks

- [x] Extend `scripts/verify.sh` with explicit expected claims and optional tag
      resolution.
- [x] Add `.github/workflows/consumer-verify.yml`.
- [x] Add `tests/scripts/verify.bats` coverage for consumer mode.
- [x] Add ADR-0013 and update the ADR index.
- [x] Update onboarding, architecture, security, testing, and delivery docs.
- [x] Add actionlint ignore for the new workflow.
- [x] Run tests, lint, pin, secret, and local act checks.

## Checks

- Act self-CI quality run passed before this branch; consumer verification needs
  GitHub Sigstore/GHCR services and is not an act target.
- `./bin/mise run test:scripts`: 167/167 tests passed.
- `actionlint`, `yamlfmt -lint`, `typos`, `shellcheck`, `shfmt -d`: passed.
- `pin-lint`, `remote-exec-lint`, `mise lock --check`, `run-manifest`,
  `secret-scan`: passed.
- `git diff --check`: passed.
- Review follow-up: consumer workflow uses the pinned ci-gates toolchain, adds
  mode output, rejects `sha-*`, validates event names, and tests explicit
  source-owner derivation. The in-run verify and publish steps re-assert trust
  anchors after `mise exec`.

## History snapshot

- Base: `0675f9d` (`feat: add in-run verification and digest promotion (#13)`).
- Branch: `feat/consumer-verification`.
- Working tree: 15 modified files, 4 new files (ADR, branch task list, consumer
  workflow, consumer guide); no tool or lockfile changes.
- Remaining release work: live Sigstore/Fulcio/Rekor verification, GHCR
  signature reads, OIDC issuance, and protected-tag promotion E2E.
