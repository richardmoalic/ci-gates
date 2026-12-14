# Consumer Onboarding & Contract

Status: **Draft for v1.0.0**. The task contract is accepted. The entry pipeline
currently implements `quality` and `secret-scan`; `build`/`test` and the
supply-chain stages are planned. Do not adopt the pipeline for production builds
until the build stage lands.

This document replaces the former standalone `CONTRACT.md` concept. The contract
is still public API: it is documented here and validated early by the platform.

## 1. Consumer repository shape

```text
my-service/
  .github/workflows/ci.yml   # calls ci-gates pipeline.yml@v1
  mise.toml                  # includes the ci-gates baseline and ci:* tasks
  mise.lock                  # generated and committed
  bin/mise                   # same committed wrapper as ci-gates
  src/...
```

The workflow stays thin. Build, test, and packaging logic live in `mise` tasks,
not in copied workflow YAML.

## 2. Required tasks

| Task | Required | Purpose |
|---|---|---|
| `ci:build` | yes | Build the repository or container target |
| `ci:test` | yes | Run the repository test suite |
| `ci:lint` | no | Optional lint step |
| `ci:package` | no | Optional packaging step |
| `ci:scan-target` | no | Optional target selection for scanning |

No `ci:release` task is required in v1. Application versioning and release
management are consumer-owned and happen outside the platform pipeline. The
platform pipeline ends at immutable digest promotion.

## 3. Contract validation

The `quality` stage checks the consumer configuration before build work starts.
A missing required task or configuration value must fail with:

- the exact missing task or variable;
- the expected contract entry;
- a link to this document.

The validation must never degrade to an opaque shell failure or a warning.

## 4. Workflow inputs and environment

The current entry point is implemented, but the full v1.0.0 schema is still
being finalized. The only input today is:

| Input | Required | Default | Purpose |
|---|---|---|---|
| `lint_task` | no | `ci:lint` | Optional consumer lint task; skipped when absent |

Adding optional inputs later is non-breaking. Build, scan, attestation, and
publish inputs will be documented when those stages land.

Consumer entry point:

```yaml
name: ci
on:
  pull_request:
  push:
    branches: [main]
permissions: {}
jobs:
  ci:
    permissions:
      contents: read
    uses: richardmoalic/ci-gates/.github/workflows/pipeline.yml@v1
```

The pipeline currently:

- `quality`: validates the required tasks, lockfile, action/image pins, remote
  execution, and commit messages; generates the tool manifest; and runs
  `ci:lint` when the consumer defines it.
- `secret-scan`: scans full history on pushes and the PR commit range on pull
  requests.

`ci:build` and `ci:test` are validated but not yet executed; the build stage is
planned. Consumers pin the protected `@v1` tag, or a full SHA for stronger
immutability. Breaking contract changes require a new major version.

## 5. Consumer responsibilities

Consumers own:

- language runtimes and build/test correctness;
- optional linting and packaging;
- application versioning and release;
- their own verification trust policy and expected identity.

Consumers do not need to copy platform gates, pin tool versions in workflow
YAML, or create a `CONTRACT.md` file.

## 6. Required repository hygiene

- `mise.toml` includes the ci-gates baseline manifest.
- `mise.lock` is committed and matches the manifest.
- `bin/mise` is committed and uses the pinned wrapper.
- Third-party actions are full-SHA pinned; images use immutable digests.
- No `curl | sh` or `wget | sh` tool installation.

## Related documents

- [`docs/architecture.md`](architecture.md)
- [`docs/security.md`](security.md)
- [`docs/testing.md`](testing.md)
- ADR-0002: consumer task contract over language detection
- ADR-0009: separate platform release from the consumer pipeline
