# Consumer Onboarding & Contract

Status: **Draft for v1.0.0**. The task contract is accepted. The entry pipeline
currently implements `quality`, `secret-scan`, and `build`; the supply-chain
stages are planned. Do not adopt the pipeline for production release builds
until `scan`, `attest`, `verify`, and `publish` land.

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
The `build` stage validates the contract again because stages are independently
callable. A missing required task or configuration value must fail with:

- the exact missing task or variable;
- the expected contract entry;
- a link to this document.

The validation must never degrade to an opaque shell failure or a warning.

## 4. Workflow inputs and environment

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

Non-container consumers set no image options. A single-container consumer adds
`packages: write` to the calling job and the image input:

```yaml
jobs:
  ci:
    permissions:
      contents: read
      packages: write
    uses: richardmoalic/ci-gates/.github/workflows/pipeline.yml@v1
    with:
      image_name: my-app
```

Inputs:

| Input | Required | Default | Purpose |
|---|---|---|---|
| `lint_task` | no | `ci:lint` | Optional consumer lint task; skipped when absent |
| `image_name` | no | empty | Image path under `ghcr.io/<owner>`; container build skipped when empty |
| `dockerfile` | no | `Dockerfile` | Dockerfile path relative to the repository root |
| `image_context` | no | `.` | Docker build context relative to the repository root |
| `image_target` | no | empty | Optional Docker build target |
| `image_platform` | no | `linux/amd64` | Single Docker build platform |

Outputs:

| Output | Purpose |
|---|---|
| `has_image` | `true` when a container image was built; empty when the image job is skipped |
| `image_ref` | Pushed image reference without a tag |
| `image_tag` | `sha-<short>` tag |
| `image_digest` | Registry manifest digest to scan, attest, and promote |

The pipeline currently:

- `quality`: validates the required tasks, lockfile, action/image pins, remote
  execution, and commit messages; generates the tool manifest; and runs
  `ci:lint` when the consumer defines it.
- `secret-scan`: scans full history on pushes and the PR commit range on pull
  requests.
- `build`: always runs `ci:build` and `ci:test` in a contents-read job. When
  `image_name` is set, a separate `packages: write` job in `image.yml` builds
  the Dockerfile, pushes `ghcr.io/<owner>/<image_name>:sha-<short>`, and outputs
  the digest. The image job does not run consumer tasks, so the Dockerfile and
  context must be self-contained; use a multi-stage Dockerfile when the image
  needs build steps.

`scan`, `attest`, `verify`, and `publish` are not implemented yet. Consumers pin
the protected `@v1` tag, or a full SHA for stronger immutability. Breaking
contract changes require a new major version.

## 5. Container build constraints

- Only GHCR images under the repository owner are supported. `image_name` is a
  lowercase path such as `my-app` or `team/my-app`; arbitrary registries are
  rejected so credentials stay scoped.
- The build is single-platform. Multi-platform image builds are planned; set
  `image_platform` to the runner platform when using arm64 runners.
- The image job needs `packages: write`. Repository workflow settings must allow
  write tokens for the event; container builds from fork pull requests cannot
  push to GHCR and fail with an actionable error.
- The image job does not share the build job's workspace and does not run
  consumer tasks. Make the Dockerfile self-contained with a multi-stage build
  instead of relying on files produced by `ci:build`.
- The platform checkout is staged outside the workspace and removed before the
  image build, so `.ci-gates` cannot accidentally enter the image context.
- `image_context` and `dockerfile` must stay inside the repository.
- The `sha-<short>` tag is immutable by convention only. Downstream stages and
  consumers use `image_digest`; promotion re-tags that digest without rebuilding.
- Pin base images by `@sha256` in the Dockerfile. `pin-lint` rejects floating
  image tags.

## 6. Consumer responsibilities

Consumers own:

- language runtimes and build/test correctness;
- optional linting and packaging;
- application versioning and release;
- their own verification trust policy and expected identity;
- Dockerfile correctness and digest-pinned base images.

Consumers do not need to copy platform gates, pin tool versions in workflow
YAML, or create a `CONTRACT.md` file.

## 7. Required repository hygiene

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
- ADR-0005: immutability gate and immutable digest promotion
- ADR-0009: separate platform release from the consumer pipeline
