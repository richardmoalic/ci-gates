# Security Requirements & Trust Model

Detailed security requirements for `ci-gates`. This expands the summary in
[`AGENTS.md`](../AGENTS.md) §5. The product scope is in [`docs/PRD.md`](PRD.md);
authoritative decisions are in [`.agent/decisions/`](../.agent/decisions/).

## 1. Trust model

Security rests on two distinct trust levels. They must never be conflated.

| Level | Who verifies | What it proves | Strength |
|---|---|---|---|
| In-run smoke verification (`verify` stage) | The pipeline itself | A signature/attestation was just produced and is readable | Smoke test only |
| Independent consumer verification (`consumer-verify.yml`) | The consuming repository, with its own trust policy | The artifact came from the expected identity/workflow and matches its digest | Real trust path |

The in-run `verify` stage catches broken signing configuration early. It is not
evidence that an artifact is trustworthy; only independent verification with a
pinned trust policy is. See ADR-0006.

## 2. Assets and threats

| Asset | Threat (STRIDE) | Control |
|---|---|---|
| Workflow definitions | Tampering | SHA-pinned actions; protected tags/branches; pin-lint gate |
| Tool binaries | Tampering / spoofing | `mise` manifest + lockfile; provenance verification; no `curl \| sh` |
| Consumer secrets | Information disclosure | Secret scanning; `env:` + `--password-stdin`; log redaction |
| Built images | Tampering / repudiation | Immutable `sha-<short>` digest; signing + provenance |
| Release artifacts | Elevation of privilege | Attestation on protected refs only; digest promotion, no rebuild |
| Vulnerability verdict | Repudiation | Deterministic blocking gate; auditable VEX exemptions |

## 3. Required controls

### 3.1 Least privilege

- Workflow root declares `permissions: {}`.
- Each job grants only the scopes it needs (`contents`, `packages`,
  `id-token`, `security-events`, etc.).
- GitHub applies caller job permissions as a compile-time ceiling across
  nested reusable workflows, even for skipped jobs. Non-container consumers
  therefore call `pipeline-noncontainer.yml` with only `actions: read`,
  `contents: read`, and `security-events: write`; they never grant `packages`
  or `id-token` permissions. Container consumers call `pipeline.yml` and grant
  `packages: write` and `id-token: write` for image build, signing, and
  promotion (ADR-0015).
- `actions/checkout` uses `persist-credentials: false`.
- Every job sets `timeout-minutes`; `concurrency` cancels superseded PR runs.

### 3.2 Immutable inputs

- Third-party actions are pinned to a full commit SHA with a version comment
  (plan: ≤ 5 glue actions per pipeline).
- Images (base and tool) are referenced by `@sha256`, never by a floating tag.
- `pin-lint` rejects floating action tags, `:latest`, undigested image
  references, and `releases/latest` downloads. It fails the job, not warns.
- `lock-check` fails when the manifest and `mise.lock` disagree.

### 3.3 No unverified remote execution

Tools are installed only through the committed `bin/mise` wrapper from the
baseline manifest and lockfile. `curl | sh` and `wget | sh` are prohibited.
Release jobs verify tool-download provenance where the distribution supports it.

### 3.4 Secret scanning

- Pushes: scan the pushed branch's full history and fail immediately on a
  finding.
- Pull requests: scan the commit range under review.
- A finding is a blocking failure; there is no warn-only mode.

### 3.5 SBOM and vulnerability gating

- Generate SPDX **and** CycloneDX SBOMs for every built target.
- Run the vulnerability scanner against the SBOM/image with an explicit policy.
  Scanner config discovery is disabled: scanners run from a temporary working
  directory, Syft gets an explicit empty config, Trivy gets `--config ""` and
  `--ignore-policy ""`, scanner `SYFT_*`/`TRIVY_*` environment configuration is
  removed, and Trivy ignore files are disabled. VEX is the only exemption
  mechanism:
  - Blocking severities: default `high,critical` (configurable per consumer).
  - `--ignore-unfixed` is applied deliberately and documented.
  - Only valid, in-scope VEX statements exempt a finding.
- Upload results as SARIF for code scanning. Fork pull requests cannot receive
  `security-events: write`; they retain SARIF in the run artifact and do not
  weaken the blocking gate.
- A non-blocking ecosystem advisory scan may run as a secondary signal.

### 3.6 VEX policy

v1 accepts Git-tracked OpenVEX documents at `.vex/vex.json` by default. The
document must have the required OpenVEX document fields, an RFC3339 UTC
`timestamp` no older than `vex_max_age_days` (default 365, maximum 36500), and
no future timestamp. `not_affected` statements require a supported OpenVEX
justification; `affected` statements require an `action_statement`. A malformed,
unsupported, future-dated, or expired document fails before scanning.

A VEX statement exempts a finding only when all of the following hold:

1. The statement matches the scanner's vulnerability ID and the SBOM component.
2. Its status is `not_affected` with a supported justification, or `fixed` and
   the deployed component version is at or above the fixed version. `affected`
   and `under_investigation` never exempt.
3. It is not expired and applies to the product under test.

Anything else fails the gate with an actionable message. Matching, including
PURL/subcomponent and fixed-version semantics, is delegated to Trivy. Supplied
statements are recorded in the job summary so they are auditable.

### 3.7 Secrets handling

- Never interpolate `secrets.*` into a `run:` line by string substitution.
- Pass secrets via `env:` or standard input (`--password-stdin`). The scan and
  attest jobs log in to GHCR with `github.token` through stdin and disable
  persisted Docker credentials.
- Redact logs; do not echo tokens, passwords, or full environment dumps.
- Keep secrets out of artifacts, SBOMs, and the run manifest.

### 3.8 Signing, attestation, and promotion

- Sign and attest (SLSA/build provenance) only on protected branches and tags.
  The container entry gates on `github.ref_protected`; the script also requires
  `REF_PROTECTED=true` and rejects non-branch/tag refs. Unprotected runs skip
  without write permissions being used; non-container consumers never request
  those permissions because they call `pipeline-noncontainer.yml`.
- Use keyless Sigstore signing: `cosign` obtains a short-lived GitHub OIDC token
  (`id-token: write`), signs the immutable `image_ref@sha256:<digest>`, and
  records the signature in Fulcio/Rekor. The attest job gets only
  `contents: read`, `packages: write`, and `id-token: write`.
- Attach SLSA v0.2 provenance after signing. The predicate records the platform
  workflow commit as builder, the caller repository/ref/commit as source, and
  the image digest as the subject. The predicate is retained in the
  `attest-results` artifact for audit; the registry digest and its signatures
  are the release contract.
- Remove `GITHUB_TOKEN`/`GITHUB_ACTOR` from the environment before cosign runs;
  authenticate GHCR writes through a temporary Docker config. Scrub
  `COSIGN_*`/`SIGSTORE_*`/`TUF_*` environment configuration inherited from
  consumer `mise.toml`, so consumers cannot substitute a key, repository, or
  identity token.
- Push images as `sha-<short>`; promote by validating and re-tagging that
  digest in the registry. Never rebuild during release.
- The in-run `verify` stage pins the Fulcio certificate identity to the platform
  repository's `attest.yml` workflow path and the GitHub OIDC issuer, and pins
  the caller repository, ref, commit, and event through the certificate claims.
  It then validates the SLSA v0.2 statement digest, exact builder commit, build
  type, and source ref/commit. It runs with only `contents: read` and
  `packages: read`, receives no `id-token`, and is a smoke check, not the
  consumer trust path.
- The `publish` stage re-verifies the signature and provenance in the publish
  job, runs only on protected Git tags, requires the target tag to equal the
  checked-out Git tag, rejects `latest` and `sha-*`, and refuses to overwrite an
  existing tag at a different digest. It promotes `image_ref@image_digest` with
  `crane copy --no-clobber` and requires the promoted tag to resolve back to the
  verified digest. It runs with only `contents: read` and `packages: write`, with
  no `id-token` and no consumer tasks.
- Releases must be traceable to the tested, signed, attested digest.
- Consumer verification pins the Fulcio certificate identity/issuer and the
  expected source/builder claims. The provenance `builder.id` is a claim, not
  cryptographic proof of the signer; verify the certificate identity and the
  registry digest together.
- The independent `consumer-verify.yml` workflow requires an image digest,
  optionally checks that a release tag resolves to it, pins the source
  repository/ref/commit/event and the exact ci-gates builder commit, and rejects
  `latest`, `sha-*`, or a tag at a different digest. It installs tools from the
  pinned ci-gates manifest and lockfile rather than the consumer toolchain, and
  reuses the smoke-check cryptographic logic in consumer mode. The job has only
  `contents: read` and `packages: read`, receives no `id-token`, writes nothing
  to the registry, and runs no consumer tasks.

### 3.9 Platform release tags

- Platform self-release is a separate manual `workflow_dispatch` workflow on
  `main`, never a consumer stage. The tag/release job has only
  `contents: write`; a separate job has only `actions: write` and
  `contents: read` to dispatch the tag self-test.
- Release tags require the repository secret `PLATFORM_TAG_SIGNING_KEY`. The
  script creates SSH-signed annotated `vX.Y.Z` and moving `vX` tags, verifies
  both signatures locally, and pushes them atomically. It rejects existing or
  older versions and major-tag moves that are not descendants, and uses a lease
  to prevent concurrent releases from overwriting the major tag.
- Release notes are generated from Conventional Commits; the GitHub release is
  created with `--verify-tag`. The workflow never rebuilds or promotes a
  consumer application artifact.
- A `GITHUB_TOKEN` tag push does not trigger `push` workflows, so the release
  workflow explicitly dispatches `self-test.yml` on the new tag. This dispatch
  is not evidence that the fixture run passed; inspect the separate run.

### 3.10 Self-test fixture credential

- `CI_GATES_FIXTURES_TOKEN` is scoped only to
  `richardmoalic/ci-gates-fixtures`; it must not grant ruleset or
  repository-administration privileges.
- Required fine-grained permissions are `contents: write`,
  `pull_requests: write`, `actions: write`, and `workflows: write`, plus
  GitHub's mandatory metadata read. `contents: write` covers ephemeral branch
  and tag operations; `pull_requests: write` covers PR-triggered fixture
  checks; `actions: write` covers run dispatch and observation; and
  `workflows: write` covers ephemeral commits that rewrite
  `.github/workflows/ci.yml`.
- **90-day lifetime policy:** the token expires no later than 90 days after
  issue and is rotated at least every 90 days. Rotate immediately if exposure
  is suspected, the repository scope changes, or the owner/identity changes.
- Rotation procedure: create the replacement with exactly the scopes above and
  a lifetime of at most 90 days, update the repository secret
  `CI_GATES_FIXTURES_TOKEN`, verify a live self-test or release dispatch
  succeeds, then revoke the old token. Never commit, log, or paste the token;
  store it only in GitHub Actions secrets.
- Fork PRs cannot access the token; when it is absent or expired, the
  self-test emits a notice and skips live execution instead of reporting a
  live pass.

## 4. Verification and response

- Consumers verify independently through `consumer-verify.yml` and their own
  trust policy (expected identity, workflow, source, builder, and digest).
- On a failed gate: do not merge, do not release, and do not weaken the gate.
- Rollback = revert the consumer pin to a prior immutable tag; rehearse it.

## 5. Traceability

| Requirement | Where enforced |
|---|---|
| NFR-1, NFR-4 (least privilege, no persisted credentials) | Workflow scaffolding, review checklist, and self-test token scope/90-day rotation policy (§3.10) |
| NFR-2, NFR-3 (SHA-pinned actions, digest images) | `pin-lint` gate |
| FR PL-2 (secret scan) | `secret-scan` stage |
| FR PL-4, PL-5 (SBOM, vuln/VEX gate, SARIF) | `scan` stage |
| FR PL-7, PL-8 (signing, attestation, verify) | `attest` + `verify` stages |
| FR PL-7 (keyless identity/provenance) | `attest` stage + ADR-0011 |
| FR PL-8 (independent verification) | Consumer `consumer-verify.yml` + trust policy |
| FR PL-9 (digest promotion) | `publish` stage + ADR-0012 |
| FR PL-10 (platform release) | Platform self-release workflow (not the consumer pipeline) |

Related ADRs: 0005, 0006, 0007, 0009, 0011, 0012, 0013.
