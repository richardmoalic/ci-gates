# ADR-0007: Trunk-based branching and least-privilege defaults

- Status: Accepted
- Date: 2026-12-10

## Context

Split-branch CI (e.g. build on `develop`, release on `main`) causes artifacts and gates to diverge and breaks digest promotion. Over-broad workflow permissions and persisted credentials expand the blast radius of a compromised job.

## Decision

Use one trunk-based lifecycle across pull requests, protected `main`, and semantic release tags. Start workflows with `permissions: {}`, grant minimal per-job permissions, set `persist-credentials: false`, enforce per-job `timeout-minutes`, and use ref-scoped `concurrency` that cancels superseded PR runs.

## Rationale

A single lifecycle keeps gate behavior identical across PR, main, and release, and ensures the release commit is the one that was built and promoted. Least-privilege defaults limit damage from any single compromised step.

## Consequences

- Releases promote the same commit that passed PR/main gates; no rebuild on a divergent branch.
- Workflows must enumerate per-job permissions explicitly (slightly more verbose).
- Concurrency cancellation must not cancel required release runs.
