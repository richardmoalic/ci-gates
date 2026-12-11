# ADR-0006: Two-level trust boundary

- Status: Accepted
- Date: 2026-12-10

## Context

Verification performed inside the build identity can be mistaken for independent end-user verification, leaving consumers without a real trust path. Self-verification that shares the build's credentials and runner cannot alone prove end-to-end integrity.

## Decision

Separate verification into (1) an in-run smoke check that validates freshly produced signatures/attestations, and (2) an independent, consumer-facing verification workflow plus a documented trust policy. True supply-chain verification is the consumer-facing path, not the in-run check.

## Rationale

A distinct verification identity and documented trust policy give consumers an independent way to validate artifacts. Keeping the in-run check as a smoke test prevents it from being over-trusted.

## Consequences

- The platform must publish and maintain a consumer verification workflow and trust policy.
- Consumers adopt an explicit verification step rather than trusting the build pipeline implicitly.
- Signature/attestation formats and trust roots become public contract.
