# ADR-0001: Reusable entry workflow with modular stages

- Status: Accepted
- Date: 2026-12-10

## Context

Consumers need one stable integration point, but individual stages must be reusable and testable in isolation. Duplicating pipeline logic per repo is the failure mode the platform exists to remove.

## Decision

Expose a single reusable entry workflow (`pipeline.yml`) that consumers call. Internally, every stage — `quality`, `secret-scan`, `build`, `scan`, `attest`, `verify`, `release`, `publish` — is an independently callable reusable workflow (`workflow_call`). The entry workflow composes them in a fixed order.

## Rationale

One entry point keeps the consumer interface ≤ 30 lines and lets the platform evolve stage internals without touching consumers. Individually callable stages allow targeted reuse, isolated self-tests, and targeted invocation (e.g. verification only) without duplication.

## Consequences

- Stage contracts (inputs/outputs) become public API and must be versioned.
- Adding or removing a stage changes the entry workflow, not consumers.
- Self-test fixtures must exercise both the composed entry workflow and individual stages.
