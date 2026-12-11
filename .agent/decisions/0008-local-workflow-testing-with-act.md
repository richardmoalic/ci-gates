# ADR-0008: Local workflow testing with act

- Status: Accepted
- Date: 2026-12-11

## Context

GitHub Actions is the only execution engine, so workflow changes are normally
validated only after a push or pull request. That creates slow feedback and
spends runner minutes on syntax, event, and script mistakes. `act` can execute
the same workflow YAML locally in Docker, but it does not reproduce GitHub
permissions, OIDC, hosted runners, SARIF/code-scanning services, attestations,
or release promotion. Local execution must not be mistaken for CI evidence.

## Decision

Adopt `act` as a developer-only local workflow runner:

- Pin `act` in the root `mise.toml` and `mise.lock`, not in the shared
  `mise/ci.toml` baseline. The locked install keeps local and CI tool provenance
  aligned; no pipeline invokes `act`.
- Provide `ci:local:dry`, `ci:local`, and `ci:local:list` mise tasks for the
  self-CI workflow.
- Default to `.github/workflows/ci.yml` and the `pull_request` event.
- Persist the container's mise tool cache in the git-ignored
  `.cache/act/mise` directory so repeated runs do not reinstall tools. The
  cache is local to act containers and is never mounted from the host mise
  install.
- Pin the act runner image by digest in `.actrc`; never use a floating runner
  image tag.
- Keep CodeQL, secret scanning, attestation, release, publish, and consumer
  verification workflows out of act.
- Treat act as a developer smoke test, never as a required check or trust path.
  GitHub Actions remains authoritative (ADR-0006).
- Do not run untrusted fork or pull-request workflows under act.

## Rationale

Act gives fast feedback on workflow YAML, event wiring, shell steps, and
lockfile/tool setup using the same committed workflow files. Keeping it in the
root manifest avoids imposing a developer-only tool on every consumer, while
the shared lockfile still makes its install reproducible. A digest-pinned runner
image prevents silent local-environment drift.

## Consequences

- Docker is required for real act runs; `act -n` remains the cheap dry run.
- The first `ci:local` run downloads and caches tools under `.cache/act/mise`;
  later runs reuse them. Delete that directory to force a clean container
  install.
- The runner image digest must be refreshed deliberately. It is not covered by
  Renovate in this iteration.
- GitHub context, permission, secret, and service behavior is approximated.
  Local failures may be act limitations rather than workflow defects.
- `./bin/mise install --locked` installs act in CI too, but no job runs it.
- CodeQL and supply-chain stages remain GitHub-only; required checks still
  decide mergeability.
