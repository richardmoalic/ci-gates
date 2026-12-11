# ADR-0003: mise-managed pinned binaries as the tool substrate

- Status: Accepted
- Date: 2026-12-10

## Context

Marketplace actions and ad-hoc `curl | sh` installers scatter versions across workflows, drift between local and CI, and expose the pipeline to upstream tampering.

## Decision

Deliver all platform CI tools as checksum/provenance-verified binaries installed by `mise` from a central baseline manifest and a multi-platform lockfile. Bootstrap `mise` via a committed, version-pinned wrapper so no third-party setup action is needed. Restrict third-party GitHub Actions to platform glue, full-SHA pinned.

## Rationale

A single locked binary substrate gives bit-for-bit reproducibility across local dev, PR runners, and release runners, and across architectures. It removes unpinned download surfaces and centralizes versions. `mise` provides cross-architecture resolution and provenance verification that scattered installers do not.

## Consequences

- Requires `linux-x64`, `linux-arm64`, and developer platforms in the lockfile.
- Tools missing from `mise` registries need a checksum-verified fallback (deferred).
- "No `curl | sh`" becomes an enforced, tested policy rather than a guideline.
