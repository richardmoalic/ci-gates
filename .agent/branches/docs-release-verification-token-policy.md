# docs/release-verification-token-policy — task list

## Scope

Publish the release verification trust anchor, add the missing repository
README, and document the maximum 90-day lifetime and rotation policy for the
`CI_GATES_FIXTURES_TOKEN` self-test credential with its exact scopes.

## Tasks

- [x] Track the public release signing key and allowed-signers file, ignore the
      private-key filename, and use the committed trust anchor in release
      verification instructions.
- [x] Add a root `README.md` with project status, adoption links, release
      verification, documentation index, and the self-test credential policy.
- [x] Document `contents: write`, `pull_requests: write`, `actions: write`,
      `workflows: write`, plus metadata read, and the 90-day expiry/rotation
      policy in security, onboarding, architecture, testing, and ADR-0014.
- [ ] Run local checks, commit signed, push branch, pass PR checks and live
      self-test, and merge.

## Checks

- `./bin/mise run test:scripts`
- `./bin/mise run lint:typos`
- `./bin/mise run lint:actionlint -- .github/workflows/*.yml`
- `./bin/mise run lint:yamlfmt -- .github lefthook.yaml`
- `./bin/mise run pin-lint`
- `./bin/mise run remote-exec-lint`
- `git -c gpg.format=ssh -c gpg.ssh.allowedSignersFile="$PWD/docs/ci-gates-release-allowed-signers" tag -v v1.0.0`
- `git diff --check`

## History snapshot

- Base: `main` at `7eae75602f1c3a442dea9ae2b5264c9bc2fcc724` (docs PR #27).
- Fixture token policy PR: `ci-gates-fixtures` #79, merged at
  `baadf6da3aa01ae94d25a39173b17bcb791d3733`.
- Release trust anchor fingerprint:
  `ED25519 SHA256:0uYBQ8f3A4r/I6exaq/11jxsxKuJASNkHsKx4N8te2M`.
