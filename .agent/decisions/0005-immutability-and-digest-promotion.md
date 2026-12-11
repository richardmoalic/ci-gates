# ADR-0005: Immutability gate and immutable digest promotion

- Status: Accepted
- Date: 2026-12-10

## Context

Floating action tags, `:latest`/bare image tags, and `releases/latest` downloads are non-deterministic and tamper-prone. Release workflows that depend on cross-run artifact downloads or rebuilds risk promoting artifacts that were never scanned, signed, or attested.

## Decision

Treat immutability and pinning as an automated gate: pin-lint and lockfile verification reject floating action tags, `:latest`, un-digested container references, and `releases/latest` downloads. Builds push a `sha-<short>` tag that resolves to the built digest, and attest that digest; release publishing verifies and re-tags the digest directly in the registry — never a rebuild or cross-run artifact download. The digest is the immutability boundary; the `sha-<short>` tag is immutable by convention only.

## Rationale

Pinning as a gate (not a guideline) guarantees deterministic, auditable inputs. Promoting by digest guarantees the released artifact is exactly the one that was tested and attested, and removes fragile cross-run coupling.

## Consequences

- Consumers must pin actions to SHAs and images to digests; the gate fails otherwise.
- Promotion depends on the release commit having a corresponding built `sha-<short>` tag; branch-model mismatches must be reconciled (see ADR-0007).
- The registry must support digest re-tagging.
