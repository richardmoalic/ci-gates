# ADR-0002: Consumer task contract over language detection

- Status: Accepted
- Date: 2026-12-10

## Context

Repositories span many languages, monorepos, and non-container apps. Detecting languages by inspecting `package.json`, `go.mod`, or `pyproject.toml` couples the platform to each ecosystem and never covers every topology.

## Decision

The platform never inspects repositories for language markers and never branches on language. Consumers implement a minimal `mise` task contract: required `ci:build` and `ci:test`; optional `ci:lint`, `ci:package`, `ci:scan-target`.

## Rationale

A task contract makes the platform language- and topology-agnostic. New languages or project shapes require only consumer tasks/inputs, never platform workflow changes. It also keeps the platform free of language-specific build adapters (a non-goal).

## Consequences

- Contract validation must fail early with actionable errors naming the missing task.
- Consumers own build/test correctness; the platform owns gates and stages.
- The contract (tasks, env vars, inputs/outputs) is versioned public API.
- The contract is documented in [`docs/onboarding.md`](../../docs/onboarding.md)
  and validated in the `quality` stage; a standalone `CONTRACT.md` is not
  required.
