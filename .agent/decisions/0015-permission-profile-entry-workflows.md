# ADR-0015: Permission-profile entry workflows for reusable calls

- Status: Accepted
- Date: 2026-12-16

> Amends [ADR-0001](0001-reusable-entry-workflow.md). The modular stage
> workflows remain independently callable; the composed entry is split by
> permission profile.

## Context

GitHub validates the permissions declared by every job reachable through a
`workflow_call` chain against the permissions granted by the caller job. The
caller job's `permissions` block is a hard ceiling applied at workflow startup,
even for jobs behind an `if:` guard that will be skipped. A missing permission
causes a `startup_failure` before any job runs; `if:` expressions cannot make
write scopes conditional.

`pipeline.yml` composes the full container pipeline. Its `image`, `attest`,
`verify`, and `publish` jobs request `packages: write`, `packages: read`, and
`id-token: write`, and `scan.yml` requests `packages: read` for private image
pulls. A non-container consumer that grants only `actions: read`,
`contents: read`, and `security-events: write` therefore fails at startup, even
though every container job would be skipped. Granting registry-write and OIDC
permissions to non-container consumers to work around this would violate the
least-privilege contract.

This was observed live in `ci-gates-fixtures` PR #7: the `app` fixture granted
only the documented non-container permissions and the consumer workflow failed
with `startup_failure` before jobs started, while the `single-image` fixture
with the container permissions ran normally.

## Decision

Expose two reusable entry workflows selected by the consumer's permission
profile, sharing the same modular stage workflows:

- **`pipeline.yml`** — full container pipeline (`.github/workflows/pipeline.yml`)
  with the existing inputs and outputs: `quality` -> `secret-scan` -> `build` ->
  `image` -> `scan` -> `attest` -> `verify` -> `publish`. Container consumers
  grant `actions: read`, `contents: read`, `security-events: write`,
  `packages: write`, and `id-token: write` to the calling job.
- **`pipeline-noncontainer.yml`** — non-container source pipeline with
  `quality` -> `secret-scan` -> `build` -> `scan`, no image, attest, verify, or
  publish stages, and no inputs or outputs for container stages. Non-container
  consumers grant only `actions: read`, `contents: read`, and
  `security-events: write`.

Add **`scan-noncontainer.yml`** with the same source-scan behavior as `scan.yml`
but without `packages: read`; container image scans keep `scan.yml` and its
`packages: read` permission. Both entry workflows call the same `quality`,
`secret-scan`, and `build` stage workflows with `$/` references.

Consumers choose the entry that matches their topology. Both entry workflows
remain thin workflow calls (≤ 30 lines) and neither branches on language. Cache
keys, inputs, and outputs stay documented in [`docs/onboarding.md`](../../docs/onboarding.md).

## Rationale

A single permission block cannot be both least-privilege for non-container
consumers and sufficient for registry pushes and keyless signing; GitHub treats
the caller permissions as an immutable top-down ceiling. Splitting the entry by
permission profile keeps the minimal caller permissions meaningful, preserves
the same security gates for each topology, and avoids granting unused write
scopes just to satisfy startup validation. Stage workflows remain independently
callable and shared.

## Consequences

- ADR-0001's single-entry statement is superseded by this permission-profile
  split; stage modularity and fixed stage order remain unchanged.
- Non-container consumers must call `pipeline-noncontainer.yml`; container
  consumers continue to call `pipeline.yml`.
- Adding a permission-heavy stage to an entry workflow requires checking every
  caller's permission ceiling; non-container entry workflows must never include
  `packages` or `id-token` requests.
- Self-test fixtures and documentation cover both entry workflows: `app` proves
  the minimal profile, while container fixtures prove the full pipeline.
- For non-container entry workflows, stages not present in the entry (such as
  `image`, `attest`, `verify`, and `publish`) are treated as `skipped` in fixture
  manifests.
