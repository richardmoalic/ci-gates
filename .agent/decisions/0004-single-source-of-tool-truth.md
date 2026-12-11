# ADR-0004: Single source of tool truth; one tool per capability

- Status: Accepted
- Date: 2026-12-10

## Context

Multiple tools per capability and multiple version sources multiply drift, cache footprint, and conflicting findings. Duplicate metadata scripts and hardcoded workflow versions recreate the sprawl the platform targets.

## Decision

Baseline tools live in one versioned `ci-gates` manifest that consumers include by release tag; consumer-specific language runtimes are locked in the consumer's multi-arch `mise.lock`. Standardize on one primary tool per capability; a second tool is allowed only as a strictly advisory signal with a genuinely distinct data source.

## Rationale

One source of truth makes drift structurally impossible and makes policy updates a single change. One tool per capability keeps versions, caches, and verdicts coherent; a distinct advisory source adds coverage without duplicating identical findings.

## Consequences

- Manifest and lockfiles must stay in sync; out-of-sync PRs fail (VR-2).
- Overrides are documented as language-runtime-only; baseline overrides surface in per-run tool inventories.
- Tool selection is a deliberate, recorded decision; ecosystem blind spots are accepted and mitigated by the advisory-only second source.
