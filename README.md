# ci-gates

Reusable, language-agnostic CI/CD and supply-chain security gates for GitHub
Actions. A consumer repository adopts the platform with one thin workflow pinned
to `@v1`, defines a small set of `ci:*` tasks, and keeps its own language
runtime and build/test logic. The platform owns the shared stages and blocking
security gates.

**Status:** `v1.0.0` released 2026-12-18 with signed `v1.0.0` and moving `v1`
tags. The container and non-container pipelines, consumer verification, and
platform self-release are implemented, and the live self-test covers all ten
`active` fixtures in
[`ci-gates-fixtures`](https://github.com/richardmoalic/ci-gates-fixtures).

## What it provides

- Reusable permission-profile entry workflows and modular stages for container
  and non-container consumers.
- Blocking gates for commit/repository hygiene, dependency pins, lockfile
  sync, remote execution, full-history/PR-range secret scanning, SBOM,
  vulnerability and OpenVEX policy, and SARIF upload.
- Keyless attestation and SLSA provenance, digest-based immutable release
  promotion, and a separate independent consumer verification workflow.
- A single locked `mise` tool baseline and multi-architecture lockfile for
  reproducible local and CI runs.
- A platform-only signed release workflow, kept separate from consumer release
  semantics.

## Adopt it

Start with the consumer contract and onboarding guide:
[`docs/onboarding.md`](docs/onboarding.md). Consumers own their runtime,
Dockerfile correctness, application versioning, and optional lint/package
logic; they never copy platform gate scripts or hardcode tool versions.

## Verify a release

Release tags are SSH-signed. The public key and allowed-signers trust anchor
are committed at
[`docs/ci-gates-release-signing-key.pub`](docs/ci-gates-release-signing-key.pub)
and
[`docs/ci-gates-release-allowed-signers`](docs/ci-gates-release-allowed-signers)
(fingerprint
`ED25519 SHA256:0uYBQ8f3A4r/I6exaq/11jxsxKuJASNkHsKx4N8te2M`):

```bash
git fetch --tags origin
git -c gpg.format=ssh \
  -c gpg.ssh.allowedSignersFile="$PWD/docs/ci-gates-release-allowed-signers" \
  tag -v v1.0.0
```

Never commit, log, or paste the private signing key; the release workflow reads
it from the `PLATFORM_TAG_SIGNING_KEY` repository secret. See
[`docs/release.md`](docs/release.md) for release evidence and verification.

## Self-test credential policy

Live fixture self-tests use the `CI_GATES_FIXTURES_TOKEN` repository secret,
limited to `richardmoalic/ci-gates-fixtures` with `contents: write`,
`pull_requests: write`, `actions: write`, and `workflows: write`, plus metadata
read. The token must expire within 90 days and is rotated at least every 90
days, and immediately on suspected exposure or scope/ownership change; see
[`docs/security.md`](docs/security.md). It must never be committed, logged, or
pasted. Fork PRs and missing tokens skip live execution rather than reporting a
live pass.

## Documentation

| Document | Purpose |
|---|---|
| [`docs/PRD.md`](docs/PRD.md) | Product scope, requirements, and metrics |
| [`docs/architecture.md`](docs/architecture.md) | Implementation architecture and boundaries |
| [`docs/onboarding.md`](docs/onboarding.md) | Consumer contract and onboarding |
| [`docs/security.md`](docs/security.md) | Security controls, trust model, and credential policy |
| [`docs/testing.md`](docs/testing.md) | Test strategy, fixtures, and harness evidence |
| [`docs/consumer-verification.md`](docs/consumer-verification.md) | Independent verification workflow and trust policy |
| [`docs/release.md`](docs/release.md) | Platform release, key verification, and recovery |
| [`docs/delivery-and-acceptance.md`](docs/delivery-and-acceptance.md) | Milestones, Definition of Done, and validation |
| [`docs/technical-traps.md`](docs/technical-traps.md) | Known traps and debugging notes |
| [`.agent/decisions/`](.agent/decisions/README.md) | Authoritative Architecture Decision Records |

## License

See [`LICENSE`](LICENSE).
