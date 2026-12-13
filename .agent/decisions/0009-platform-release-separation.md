# ADR-0009: Separate platform release from the consumer pipeline

- Status: Accepted
- Date: 2026-12-11

## Context

An earlier blueprint placed a `release` stage configured with release-please inside
the reusable consumer pipeline. That conflates two different lifecycles:

- releasing the `ci-gates` platform itself;
- releasing an application in a consumer repository.

Consumer release strategies are language- and product-specific. Imposing
release-please, Conventional Commits, and a release configuration on every
consumer would violate the language- and topology-independence goals. It would
also add a third-party action and write permissions to a pipeline whose job is
to gate and promote artifacts.

The platform still needs its own signed semver releases and a moving `@v1` tag.

## Decision

- The shared consumer pipeline ends at `publish`. Its stages are `quality`,
  `secret-scan`, `build`, `scan`, `attest`, `verify`, and `publish`.
- `publish` promotes an already-built, attested digest. It does not run
  release-please and does not rebuild.
- Consumer application versioning and release management are out of scope. A
  consumer may run its own release workflow outside the platform pipeline.
- Platform self-release is a separate, platform-only workflow. It creates signed
  semver tags (`vX.Y.Z`) and the moving major tag (`@vX`) and generates release
  notes from Conventional Commits.
- Release-please is optional and platform-only. It must never become a
  `workflow_call` consumer stage. Before adoption, verify that its bot commits
  satisfy the repository's signed-commit ruleset.
- This ADR amends ADR-0001 by removing `release` from the shared pipeline stage
  list. The reusable-entry-workflow and independently-callable-stage decisions
  remain in force.

## Rationale

Separating the lifecycles keeps the consumer API smaller and avoids imposing a
release tool on unrelated languages. The platform can change its own release
automation without changing consumers, and consumers can release on their own
schedule. Immutable digest promotion remains the platform's release boundary;
application versioning remains the consumer's responsibility.

## Consequences

- The consumer pipeline has seven stages, not eight.
- `docs/PRD.md`, delivery milestones, security traceability, and AGENTS
  architecture references must not describe a shared `release` stage.
- A platform self-release workflow is still required for `v1.0.0` and `@v1`.
- Release-please, if adopted, adds a platform-maintenance dependency and write
  permissions; it does not affect the reusable consumer contract.
- Consumer onboarding must state that application release is consumer-owned and
  that no `ci:release` task is required in v1.
