# Consumer Onboarding & Contract

Status: **v1.0.0 released**. The task contract is accepted. The entry pipelines
implement `quality`, `secret-scan`, `build`, `scan`, `attest`, `verify`, and
`publish` (`attest`, `verify`, and `publish` are container-only). The independent
consumer verification workflow is implemented in
[`docs/consumer-verification.md`](consumer-verification.md) and validated on
`single-image` run `50190151125`. The platform fixture self-test harness is
implemented in `.github/workflows/self-test.yml` and live-validated: all ten
canonical fixture branches are active at `@v1`/`?ref=v1`, PR and post-release
runs passed all ten fixtures, and `CI_GATES_FIXTURES_TOKEN` is configured only
in the platform repository. External maintainer onboarding validation remains
follow-up work.

This document replaces the former standalone `CONTRACT.md` concept. The contract
is still public API: it is documented here and validated early by the platform.

## 1. Consumer repository shape

```text
my-service/
  .github/workflows/ci.yml   # calls ci-gates pipeline-noncontainer.yml@v1 (non-container)
                             # or pipeline.yml@v1 (container)
  mise.toml                  # includes the ci-gates baseline and ci:* tasks
  mise.lock                  # generated and committed
  bin/mise                   # same committed wrapper as ci-gates
  src/...
```

The workflow stays thin. Build, test, and packaging logic live in `mise` tasks,
not in copied workflow YAML.

External consumers include the `ci-gates` baseline manifest in `mise.toml` via
a pinned `git::` reference (`?ref=v1`, a semver tag, or a full commit SHA), then
declare their language runtimes and `ci:*` tasks and commit `mise.lock`:

```toml
include = [
  "git::https://github.com/richardmoalic/ci-gates.git//mise/ci.toml?ref=v1",
]

[settings]
lockfile = true
lockfile_platforms = ["linux-x64", "linux-arm64", "macos-x64", "macos-arm64"]

[tasks."ci:build"]
run = "..."

[tasks."ci:test"]
run = "..."
```

Generate and update the lockfile with `./bin/mise lock`. `pin-lint` rejects
floating `?ref=main`/`?ref=master` or unpinned `oci::`/`zip::` includes in
`mise.toml`, and `contract-check` rejects missing or commented-out baseline
includes.

## 2. Required tasks

| Task | Required | Purpose |
|---|---|---|
| `ci:build` | yes | Build the repository or container target |
| `ci:test` | yes | Run the repository test suite |
| `ci:lint` | no | Optional lint step |
| `ci:package` | no | Optional packaging step |
| `ci:scan-target` | no | Optional target selection for scanning |

`ci:scan-target`, when present, runs in the `scan` job and must print exactly
one repository-relative path to scan (for example `dist`). The path must exist
and stay inside the repository. The optional task is for consumers whose
scannable artifact is not the repository root; it runs in the scan checkout, so
it must not assume files produced by the separate build job are still present.
Without the task, non-container scans use the repository root.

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

Consumers choose the reusable entry matching their permission profile
(ADR-0015). GitHub validates reusable-workflow permissions at startup against
the caller job's `permissions` block, even for skipped jobs, so a single entry
cannot both require no registry/OIDC write scopes for non-container consumers
and push/sign containers.

Non-container entry point (`pipeline-noncontainer.yml`):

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
      actions: read
      contents: read
      security-events: write
    uses: richardmoalic/ci-gates/.github/workflows/pipeline-noncontainer.yml@v1
```

`security-events: write` lets the scan stage upload SARIF to code scanning.
`actions: read` is required for SARIF upload from private repositories. Fork
pull requests cannot receive `security-events: write`; the scan gate still
runs and SARIF remains in the `scan-results` artifact, but GitHub code scanning
upload is skipped for those runs. This entry runs only `quality`,
`secret-scan`, `build`, and `scan`; it neither requests nor uses `packages`
or `id-token` permissions.

Container entry point (`pipeline.yml`):

```yaml
on:
  pull_request:
  push:
    branches: [main]
    tags: ["v*"]
permissions: {}
jobs:
  ci:
    permissions:
      actions: read
      contents: read
      id-token: write
      packages: write
      security-events: write
    uses: richardmoalic/ci-gates/.github/workflows/pipeline.yml@v1
    with:
      image_name: my-app
```

A single-container consumer grants `packages: write` and `id-token: write` to
the calling job and supplies the image input. `id-token: write` lets the attest
stage obtain a short-lived GitHub OIDC token; signing only happens on protected
branches and tags after the scan gate passes. `github.ref_protected` is true
only for refs covered by a repository ruleset or classic branch/tag protection.
Protect the release branches and tags; without a protection rule, attestation
skips even on `main` or a version tag.

The container pipeline builds, scans, attests, and smoke-verifies images on
protected branches and tags. Publication is limited to protected Git tags: when
the caller workflow runs on `refs/tags/<tag>` (for example a tag push or a
release event), the `publish` stage promotes the verified digest to that exact
Git tag. Protect release tags and make the consumer workflow trigger on them;
unprotected tags skip publication, and the publisher refuses to overwrite a tag
pointing at a different digest.

Add protected tag triggers (or invoke the pipeline from a protected release
workflow) when the consumer wants `publish` to run. A branch-only workflow
still builds, scans, attests, and verifies but will not publish.

Inputs (both entries accept the shared inputs; only `pipeline.yml` accepts image
inputs):

| Input | Entry | Required | Default | Purpose |
|---|---|---|---|---|
| `lint_task` | both | no | `ci:lint` | Optional consumer lint task; skipped when absent |
| `image_name` | `pipeline.yml` | no | empty | Image path under `ghcr.io/<owner>`; container build skipped when empty |
| `dockerfile` | `pipeline.yml` | no | `Dockerfile` | Dockerfile path relative to the repository root |
| `image_context` | `pipeline.yml` | no | `.` | Docker build context relative to the repository root |
| `image_target` | `pipeline.yml` | no | empty | Optional Docker build target |
| `image_platform` | `pipeline.yml` | no | `linux/amd64` | Single Docker build platform |
| `scan_severity` | both | no | `high,critical` | Comma-separated blocking vulnerability severities |
| `scan_ignore_unfixed` | both | no | `true` | Ignore findings without a fixed version |
| `vex_file` | both | no | `.vex/vex.json` | Git-tracked OpenVEX file; missing default file means no exemptions |
| `vex_max_age_days` | both | no | `365` | Maximum age of the VEX document timestamp |

Outputs:

| Output | Entry | Purpose |
|---|---|---|
| `has_image` | `pipeline.yml` | `true` when a container image was built; empty when the image job is skipped |
| `image_ref` | `pipeline.yml` | Pushed image reference without a tag |
| `image_tag` | `pipeline.yml` | `sha-<short>` tag |
| `image_digest` | `pipeline.yml` | Registry manifest digest to scan, attest, and promote |
| `has_scan` | both | `true` when the scan stage produced results |
| `scan_target` | both | Immutable image reference or repository-relative path scanned |
| `scan_artifact` | both | Artifact name containing SBOMs, reports, and the summary |
| `sbom_spdx` | both | SPDX SBOM filename inside the scan artifact |
| `sbom_cyclonedx` | both | CycloneDX SBOM filename inside the scan artifact |
| `trivy_report` | both | Trivy JSON filename inside the scan artifact |
| `sarif` | both | SARIF filename inside the scan artifact; empty when unavailable |
| `has_sarif` | both | `true` when SARIF was generated |
| `has_attestation` | `pipeline.yml` | `true` when the image digest was signed and attested; empty when skipped |
| `signed_digest` | `pipeline.yml` | Full image reference including the signed digest |
| `builder_id` | `pipeline.yml` | SLSA builder identity recorded in provenance |
| `builder_sha` | `pipeline.yml` | Exact ci-gates commit recorded as the provenance builder |
| `provenance_file` | `pipeline.yml` | Provenance filename inside the attest artifact |
| `attestation_artifact` | `pipeline.yml` | Artifact name containing provenance and summary |
| `has_verification` | `pipeline.yml` | `true` when the signature and SLSA provenance were verified; empty when skipped |
| `verified_digest` | `pipeline.yml` | Full image reference including the verified digest |
| `certificate_identity` | `pipeline.yml` | Pinned Fulcio certificate identity pattern used for verification |
| `oidc_issuer` | `pipeline.yml` | Pinned OIDC issuer used for verification |
| `verification_artifact` | `pipeline.yml` | Artifact name containing the verification report and summary |
| `published` | `pipeline.yml` | `true` when the verified digest was promoted to the release tag; empty when skipped |
| `publish_mode` | `pipeline.yml` | `created` or `unchanged` when an existing tag already pointed at the digest |
| `published_ref` | `pipeline.yml` | Full image reference including the immutable release tag |
| `published_digest` | `pipeline.yml` | Digest resolved from the promoted release tag |
| `published_tag` | `pipeline.yml` | Immutable release tag applied to the digest |
| `publish_artifact` | `pipeline.yml` | Artifact name containing the publish report and summary |

The entry pipelines currently:

- `quality`: validates the required tasks, lockfile, action/image pins, remote
  execution, and commit messages; generates the tool manifest; and runs
  `ci:lint` when the consumer defines it.
- `secret-scan`: scans the checked-out branch's full history on pushes and the
  PR commit range on pull requests.
- `build`: always runs `ci:build` and `ci:test` in a contents-read job. When
  `image_name` is set, a separate `packages: write` job in `image.yml` builds
  the Dockerfile, pushes `ghcr.io/<owner>/<image_name>:sha-<short>`, and outputs
  the digest. The image job does not run consumer tasks, so the Dockerfile and
  context must be self-contained; use a multi-stage Dockerfile when the image
  needs build steps.
- `scan`: generates SPDX and CycloneDX SBOMs, runs the blocking Trivy
  vulnerability gate, converts results to SARIF, and uploads `scan-results`
  artifacts. Container targets use `image_ref@image_digest`; non-container
  targets use `ci:scan-target` or the repository root. `pipeline-noncontainer.yml`
  calls `scan-noncontainer.yml` without `packages: read`; `pipeline.yml` calls
  `scan.yml` with `packages: read` for private GHCR image pulls. The optional OSV
  advisory scan is a secondary, non-blocking signal.
- `attest`: on protected branches/tags, after a successful container scan, signs
  `image_ref@image_digest` with keyless Sigstore and attaches SLSA v0.2
  provenance. It uploads an `attest-results` audit artifact and writes
  `has_attestation`, `signed_digest`, `builder_id`, `builder_sha`, and related
  outputs. It does not run consumer tasks, does not receive consumer secrets,
  and skips cleanly for non-container consumers and unprotected refs.
- `verify`: in-run smoke check after attestation. It pins the Fulcio certificate
  identity to the platform `attest.yml` workflow path and the GitHub OIDC issuer,
  pins the caller repository, ref, commit, and event through the certificate
  claims, verifies the signature and SLSA provenance, and validates the
  statement's digest, exact builder commit, build type, and source ref/commit.
  It is read-only (`contents: read`, `packages: read`) and uploads
  `verify-results`. This is a smoke check, not the independent consumer trust
  path.
- `publish`: on protected Git tags, re-verifies the signature and provenance,
  rejects non-tag refs, `latest`, and `sha-*` tags, and promotes
  `image_ref@image_digest` to the Git tag with `crane copy --no-clobber` without
  rebuilding. It refuses to overwrite a tag at a different digest, treats the
  same digest as an idempotent success, and requires the promoted tag to resolve
  back to the verified digest before uploading `publish-results`.

Consumers pin the protected `@v1` tag, or a full SHA for stronger immutability.
Breaking contract changes require a new major version.

## 5. Scan policy and VEX

The scan stage produces `sbom.spdx.json` and `sbom.cyclonedx.json`, a Trivy JSON
report, SARIF, an optional OSV advisory report, and `summary.md` in the
`scan-results` artifact (7-day retention). The blocking verdict is Trivy's
vulnerability result against the image digest or, for non-container targets, the
generated CycloneDX SBOM. The OSV scan is advisory only and never changes it.

The default policy blocks `high,critical` findings and applies
`--ignore-unfixed` deliberately. Both are inputs so a consumer can make the
policy stricter or include unfixed findings, but neither can silently downgrade
the gate to warnings. Scanner config discovery is disabled: consumer
`.syft.yaml`/`.trivy.yaml` files, `SYFT_*`/`TRIVY_*` environment configuration,
and Trivy ignore files (`.trivyignore`) are ignored, so VEX is the only
exemption mechanism.

VEX exemptions are Git-tracked OpenVEX documents. The default path is
`.vex/vex.json`; a missing default file (including `./.vex/vex.json`) means no
exemptions. A configured non-default path that does not exist is an error. The
document must have the required OpenVEX document fields, an RFC3339 UTC
`timestamp` no older than `vex_max_age_days` (maximum 36500), and no future
timestamp. `not_affected` statements require a supported OpenVEX justification;
`affected` statements require an `action_statement`; `under_investigation` never
exempts a finding. Trivy matches statements to the scanner's vulnerability ID
and package URL (PURL) or subcomponent and applies the fixed-version rule; a
statement that does not match the product does not suppress the finding.

```json
{
  "@context": "https://openvex.dev/ns/v0.2.0",
  "@id": "https://example.invalid/vex/my-app",
  "author": "my-team",
  "timestamp": "2026-12-14T00:00:00Z",
  "version": 1,
  "statements": [
    {
      "vulnerability": {"name": "CVE-2026-0001"},
      "products": [{"@id": "pkg:npm/lodash@4.17.20"}],
      "status": "not_affected",
      "justification": "vulnerable_code_not_in_execute_path"
    }
  ]
}
```

Keep VEX files and SBOM inputs free of secrets. The scan job receives no
consumer secrets. It runs with `actions: read`, `contents: read`, and
`security-events: write`; only the container `scan.yml` path adds
`packages: read`. For GHCR, it passes `github.token` through the environment
and logs in with `--password-stdin`; the token never appears on a command line.
Container consumers already grant `packages: write` to the calling job, which
includes read access for the separate scan job.

## 6. Container build constraints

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
- Release tags are write-once. `publish` runs only on a protected Git tag and
  promotes to that tag; it fails if the tag already points at a different digest
  and never moves a published tag. Roll back by reverting to a prior immutable
  tag, not by rewriting the broken one. Release tag names must also be valid OCI
  tags (letters, digits, `.`, `_`, `-`; no `/`).
- The scan stage pulls `image_ref@image_digest` from the registry, so the image
  must be readable by the runner. It never scans the mutable tag.
- Build-job files are not present in the separate scan job. Non-container
  consumers that scan built output must use a `ci:scan-target` task that creates
  or locates that output in the scan checkout, or scan committed inputs.
- Pin base images by `@sha256` in the Dockerfile. `pin-lint` inspects tracked
  `Dockerfile*` files and rejects `:latest`, variable base references, and
  unpinned `FROM` tags.
- `pipeline.yml` scopes concurrency per workflow, ref, `image_name`, and
  `image_target`, but stage artifacts (`scan-results`, `attest-results`,
  `verify-results`, `publish-results`) and scalar pipeline outputs are still
  single-target; multi-image support in one run is a planned increment.

## 7. Independent verification

The in-run `verify` stage is a smoke check, not the consumer trust path. Call
`richardmoalic/ci-gates/.github/workflows/consumer-verify.yml@v1` after
publication, or later from a manual/scheduled workflow, to verify the released
digest against your pinned source, builder commit, and image digest. The
workflow uses the pinned ci-gates toolchain, not your `bin/mise` or tasks. See
[`docs/consumer-verification.md`](consumer-verification.md) for the trust-policy
inputs, outputs, same-run and historical examples, and limitations. The calling
job needs only `contents: read` and `packages: read`; verification does not use
OIDC or registry writes.

## 8. Consumer responsibilities

Consumers own:

- language runtimes and build/test correctness;
- optional linting and packaging;
- application versioning and release;
- their own verification trust policy and expected identity;
- Dockerfile correctness and digest-pinned base images.

Consumers do not need to copy platform gates, pin tool versions in workflow
YAML, or create a `CONTRACT.md` file.

## 9. Required repository hygiene

- `mise.toml` includes the ci-gates baseline manifest.
- `mise.lock` is committed and matches the manifest.
- `bin/mise` is committed and uses the pinned wrapper.
- Third-party actions are full-SHA pinned; images use immutable digests.
- No `curl | sh` or `wget | sh` tool installation.

## 10. Platform self-test (maintainers)

Consumers do not configure the platform self-test. It runs only in the
`ci-gates` repository against fixture consumers in the separate public
`ci-gates-fixtures` repository (ADR-0014). On trusted same-repository PRs, `v*`
release tags, and manual dispatch, `.github/workflows/self-test.yml` reads
schema-v2 `fixtures.json`, creates ephemeral SHA-pinned branches, and runs each
selected `bootstrap`/`active` fixture through a PR, protected E2E tag, or branch
dispatch as appropriate. Assertions check exact per-job conclusions, consumer
verification, and required artifacts. All ten canonical fixture branches are
currently `active`. Live harness evidence includes PR run `50326032849` at
`5fb296e` and post-release dispatch `50334194461` on `v1.0.0` (`01abab3`), both
passing all ten fixtures; the initial post-release dispatch `50330926188` failed
on a transient upstream `git-upload-pack` HTTP 403 and was replaced by a fresh
dispatch because write-once E2E tags cannot be reused.

Live execution requires a repository secret `CI_GATES_FIXTURES_TOKEN` scoped to
`ci-gates-fixtures` with `contents: write`, `pull_requests: write`,
`actions: write`, and `workflows: write` (GitHub also requires metadata read).
The token must expire within 90 days and is rotated at least every 90 days, and
immediately on suspected exposure or scope/ownership change; create the
replacement with the same scopes, update the secret, verify a live run, then
revoke the old token. See [`docs/security.md`](security.md). The token creates
and deletes ephemeral branches and pull requests, pushes
pin-rewritten commits that modify `.github/workflows/ci.yml`, dispatches
`workflow_dispatch` fixtures, and reads run conclusions and artifacts; it must
not grant ruleset or repository-administration privileges. Fork PRs skip the job
and rely on platform self-CI; when the secret is absent or expired, a notice is
emitted and live steps are skipped rather than claiming a live pass. Use
`./bin/mise run self-test` to invoke the harness manually with the same
environment variables; `SELF_TEST_DRY_RUN=true` only prints the fixture/trigger
plan and is not live evidence. The harness closes its PRs and deletes ephemeral
branches, retains write-once E2E tags for audit, and never weakens a gate or
policy to make a fixture pass.

## Related documents

- [`docs/architecture.md`](architecture.md)
- [`docs/security.md`](security.md)
- [`docs/testing.md`](testing.md)
- [`docs/consumer-verification.md`](consumer-verification.md)
- ADR-0002: consumer task contract over language detection
- ADR-0005: immutability gate and immutable digest promotion
- ADR-0006: two-level trust boundary
- ADR-0009: separate platform release from the consumer pipeline
- ADR-0012: in-run verification and immutable digest promotion
- ADR-0013: independent consumer verification workflow and trust policy
- ADR-0014: fixture consumer repositories and self-test harness
- ADR-0015: permission-profile entry workflows
