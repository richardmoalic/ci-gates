# Consumer Verification & Trust Policy

Status: **Implemented for v1.0.0; live Sigstore/GHCR E2E pending.** This is the
independent trust path required by ADR-0006. The pipeline's in-run `verify`
stage is only a smoke check; do not treat it as end-user verification.

## 1. What independent verification proves

`consumer-verify.yml` verifies a released image digest against a trust policy
that the consumer controls. It proves:

- the image digest carries a valid keyless Sigstore signature;
- the signing certificate identity is the ci-gates `attest.yml` workflow and the
  OIDC issuer is GitHub Actions;
- the certificate's source repository, ref, commit, and trigger match the
  consumer's expected values;
- the signed SLSA v0.2 provenance matches the image digest, the exact ci-gates
  builder commit, the build type, the source URI/commit, and the image
  parameter;
- when a release tag is supplied, the tag resolves to the same digest.

It does **not** prove that the build was hermetic or that every build input was
attested. The provenance `builder.id` is a claim; the certificate identity and
digest are the cryptographic anchors. The workflow pins the ci-gates
`attest.yml` path and the issuer, and checks the exact builder commit from the
signed provenance. Protect the ci-gates branches and tags, and keep the
platform workflow pinned to a protected ref; a signature produced by an
untrusted ci-gates ref is outside this trust policy.

## 2. Trust policy inputs

Pin every value that identifies the artifact and its origin. The workflow
enforces the certificate identity and issuer; the consumer supplies the
expected source and builder.

| Input | Required | Default | Purpose |
|---|---|---|---|
| `image_ref` | yes | none | GHCR image without a tag or digest |
| `image_digest` | yes | none | Immutable `sha256:` digest to verify |
| `image_tag` | no | empty | Release tag that must resolve to `image_digest` |
| `source_repository` | no | caller repository | Expected source `owner/repository` |
| `source_ref` | no | caller ref | Expected source branch or tag ref |
| `source_digest` | no | caller SHA | Expected source commit |
| `source_event` | no | caller event | Expected certificate workflow trigger |
| `builder_sha` | no | this workflow's commit | Exact ci-gates commit that built the attestation |

The defaults are for verifying an artifact built from the current caller ref and
commit, such as immediately after a tag release. For a later audit, incident
review, or scheduled check, pass all expected source and builder values
explicitly.

Do not pass `latest`, a mutable tag without `image_digest`, or a builder commit
you have not reviewed. The workflow rejects `latest` and a tag that resolves to
a different digest.

## 3. Same-run release verification

Call the pipeline and the consumer verification workflow in the same release
workflow. Pin both calls to the same ci-gates ref so the default `builder_sha`
matches the pipeline's attestation builder.

```yaml
name: release
on:
  push:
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
  verify:
    needs: ci
    if: ${{ needs.ci.outputs.published == 'true' }}
    permissions:
      contents: read
      packages: read
    uses: richardmoalic/ci-gates/.github/workflows/consumer-verify.yml@v1
    with:
      image_ref: ${{ needs.ci.outputs.image_ref }}
      image_digest: ${{ needs.ci.outputs.published_digest }}
      image_tag: ${{ needs.ci.outputs.published_tag }}
      source_ref: ${{ github.ref }}
      source_digest: ${{ github.sha }}
      source_event: push
```

The published outputs come from the protected-tag `publish` stage. If `publish`
skipped, the verification job does not run. Deploy the `verified_digest` output
(`image_ref@sha256:...`), not the mutable tag; the tag check is a point-in-time
guard, not a deployment reference.

## 4. Historical verification

Record the source and builder identity when a release is published. The pipeline
outputs `builder_sha` and `builder_id`; the attestation artifact also contains
the provenance. For a later audit, keep those values in a committed release
record and read the record in the workflow. Do not accept the expected digest,
source commit, or builder commit from `workflow_dispatch` inputs: anyone with
dispatch rights can pass self-consistent values and obtain a green artifact for
an image that is not the recorded release.

Example committed record, `.github/releases/v1.2.3.json`:

```json
{
  "image_digest": "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "source_digest": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
  "builder_sha": "cccccccccccccccccccccccccccccccccccccccc"
}
```

```yaml
name: verify-release
on:
  workflow_dispatch:
    inputs:
      release:
        description: Committed release record name (for example v1.2.3)
        required: true
permissions: {}
jobs:
  policy:
    runs-on: ubuntu-24.04
    permissions:
      contents: read
    outputs:
      digest: ${{ steps.read.outputs.digest }}
      source_digest: ${{ steps.read.outputs.source_digest }}
      builder_sha: ${{ steps.read.outputs.builder_sha }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - id: read
        run: |
          set -euo pipefail
          release="${{ inputs.release }}"
          [[ "$release" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 1
          record=".github/releases/${release}.json"
          test -f "$record"
          jq -r '"digest=" + .image_digest, "source_digest=" + .source_digest, "builder_sha=" + .builder_sha' "$record" >>"$GITHUB_OUTPUT"
  verify:
    needs: policy
    permissions:
      contents: read
      packages: read
    uses: richardmoalic/ci-gates/.github/workflows/consumer-verify.yml@v1
    with:
      image_ref: ghcr.io/my-org/my-app
      image_digest: ${{ needs.policy.outputs.digest }}
      image_tag: ${{ inputs.release }}
      source_repository: my-org/my-app
      source_ref: refs/tags/${{ inputs.release }}
      source_digest: ${{ needs.policy.outputs.source_digest }}
      source_event: push
      builder_sha: ${{ needs.policy.outputs.builder_sha }}
```

`image_ref` and `source_repository` are literal examples; replace them with your
repository and GHCR path. Commit the release record on a protected branch, and
do not infer the digest or builder commit from a mutable tag during an audit.

## 5. Permissions and secret handling

The verification job is read-only:

```yaml
permissions:
  contents: read
  packages: read
```

The reusable workflow sets the same job permissions and declares
`permissions: {}` at its root. It does not receive `id-token`, does not write to
the registry, and does not run consumer tasks. It logs in to GHCR with
`github.token` through `--password-stdin`; the token is removed from the
environment before `cosign` runs and credentials live only in a temporary
`DOCKER_CONFIG`. The uploaded `consumer-verify-results` artifact contains the
verification report and summary, not credentials. A failed verification writes
a failure summary so the artifact and job summary retain the failed verdict.

For private GHCR packages, the consumer workflow token must be allowed to read
packages. A fork pull request cannot receive elevated permissions; run
verification on trusted refs or a schedule.

The workflow checks out the pinned ci-gates repository at the called workflow
commit and installs tools from its committed `mise.toml` and `mise.lock`. It
does not use the consumer's `bin/mise`, lockfile, or tasks. A third-party
verifier uses the same pinned ci-gates toolchain and sets
`source_repository`/`image_ref` to the producer's values.

## 6. Outputs

| Output | Meaning |
|---|---|
| `verified` | `true` when signature and provenance verification passed |
| `image_ref` / `image_digest` | Verified image reference and digest |
| `image_tag` | Release tag checked against the digest, if supplied |
| `verified_digest` | Full `image_ref@sha256:<digest>` reference |
| `source_repository` / `source_ref` / `source_digest` / `source_event` | Pinned source claims |
| `builder_id` / `builder_sha` | Pinned SLSA builder identity and commit |
| `certificate_identity` / `oidc_issuer` | Pinned keyless identity and issuer |
| `verification_artifact` | `consumer-verify-results` |

## 7. Operational guidance

- Pin this workflow to the protected `@v1` tag or a full ci-gates SHA. The
  platform release process owns the moving major tag; consumers own their
  verification invocation.
- Verify the digest, not only the tag. Tag promotion is write-once by
  convention; registry-side immutability is recommended.
- Roll back by updating the consumer deployment to a prior immutable digest or
  tag; do not rewrite a released tag.
- A failed verification is blocking. Do not deploy, and do not weaken or skip
  the policy to make it pass.
- Keep the policy in Git so changes to the expected source, builder, or digest
  are reviewable.

## Related documents

- [`docs/onboarding.md`](onboarding.md)
- [`docs/security.md`](security.md)
- [`docs/architecture.md`](architecture.md)
- ADR-0006: two-level trust boundary
- ADR-0012: in-run verification and digest promotion
- ADR-0013: independent consumer verification workflow and trust policy
