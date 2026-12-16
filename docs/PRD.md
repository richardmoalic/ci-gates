# PRD — `ci-gates`: Reusable CI/CD & Supply-Chain Platform

| Field | Value |
|---|---|
| Status | Draft for review |
| Version | 2.1 |
| Date | 2026-12-11 |
| Target Release | `ci-gates` v1.0.0 |
| How & Why (decisions) | [`.agent/decisions/`](../.agent/decisions/) |

`ci-gates` is a reusable, language-agnostic CI/CD and supply-chain security platform. A repository adopts it with one thin workflow (~30 lines of YAML) and a small standardized task set (`ci:build`, `ci:test`, optional `ci:lint`/`ci:package`). The platform owns the shared delivery and security stages — hygiene, secret scanning, SBOM, vulnerability/VEX gating, signing/provenance, verification, and digest promotion — so consumers own only their language-specific build, test, and packaging logic.

## 1. Problem & Context

Multi-repository, multi-language teams repeatedly reimplement the same delivery controls, and the copies drift. Recurring failure modes:

| Problem | Impact |
|---|---|
| Workflow copy-paste sprawl | Per-repo workflows diverge; a policy or security update becomes manual multi-repo churn. |
| Fragmented tool versions | Versions drift across workflow YAML, Dockerfiles, and scripts, breaking local↔CI reproducibility. |
| Unpinned supply-chain inputs | Floating action tags, `:latest` images, and `curl \| sh` installers invite tampering and non-deterministic builds. |
| Non-blocking security checks | Warn-only scanners let vulnerable or leaked artifacts reach registries. |
| Fragile release promotion | Cross-run artifact downloads or rebuilds risk promoting unverified or mismatched artifacts. |
| Language-coupled pipelines | Workflows tied to one runtime or a root `Dockerfile` exclude apps, monorepos, and multi-image repos. |
| Weak trust boundary | In-build self-verification is mistaken for independent end-user verification. |

`ci-gates` treats CI/CD as a versioned, self-testing product: shared gates are reusable, reproducibly tooled, and independently verifiable. Architecture decisions and their rationale are recorded as ADRs in [`.agent/decisions/`](../.agent/decisions/).

## 2. Goals & Success Metrics

### 2.1 Goals

| ID | Goal | Outcome |
|---|---|---|
| G1 | Reuse over duplication | Onboard any repo with ≤ 30 lines of YAML in ≤ 30 minutes. |
| G2 | Single source of tool truth | One baseline manifest + lockfile; zero hardcoded tool versions in consumer workflows. |
| G3 | Real security gates | Deterministic failure on leaked secrets, pin/policy violations, or unexempted HIGH/CRITICAL CVEs. |
| G4 | Bit-for-bit reproducibility | Identical locked tool versions for local dev, PR runners, and release runners across architectures. |
| G5 | Immutable release promotion | Promote an already-built, attested image digest with no cross-run artifacts or rebuilds. |
| G6 | Language & topology independence | New language, non-container app, or multi-image repo changes only consumer tasks, inputs, and the permission-profile entry choice. |
| G7 | Verifiable trust boundary | Every released artifact has an SBOM, signature, provenance, and an independent verification path. |

### 2.2 Success Metrics (90 days post-v1.0.0)

| Metric | Target |
|---|---|
| Time to onboard a repository | ≤ 30 minutes |
| Workflow YAML per consumer repo | 1 file, ≤ 30 lines |
| Unpinned artifacts (`:latest`, floating actions, unverified downloads) | 0 |
| Releases/merges bypassing unexempted HIGH/CRITICAL gates | 0 |
| Platform update propagation to consumer PRs | ≤ 24 h automated; merged ≤ 1 week |
| PR pipeline duration (excl. queue) | p50 ≤ 10 min / p95 ≤ 20 min |
| Third-party GitHub Actions per pipeline | ≤ 5, 100% SHA-pinned |
| Adopted repositories | ≥ 5 (container + non-container) |

## 3. Functional Requirements ("What")

Priority: **M** = Must (v1.0.0) · **S** = Should (v1.x) · **C** = Could (future). Detailed schemas, inputs/outputs, and policies belong in the per-scope specifications; non-functional requirements (NFR-1…NFR-9) are listed in [`delivery-and-acceptance.md`](delivery-and-acceptance.md).

**Platform & reuse**
- **FR-1 (M).** Permission-profile reusable entry workflows (`pipeline.yml` for containers, `pipeline-noncontainer.yml` for non-container consumers) cover PRs, protected-branch pushes, and release events.
- **FR-2 (M).** Each stage (`quality`, `secret-scan`, `build`, `scan`, `attest`, `verify`, `publish`) is independently callable. Platform self-release is separate from the consumer pipeline.
- **FR-3 (M).** Semver release tags (`v1.x.y`) plus a moving major tag (`@v1`); breaking changes only in a new major.
- **FR-4 (M).** Support non-container, single-container, and multi-image repos via permission-profile entries and inputs, without branching on language.
- **FR-5 (M).** One trunk-based lifecycle across PRs, protected `main`, and release tags.
- **FR-6 (M).** Self-test on every change: linting, pin policies, and fixture consumer repos.
- **FR-7 (S).** Monorepo support via directory-scoped tasks and matrix dispatch.
- **FR-8 (C).** `init` scaffolder to bootstrap workflow, manifest, wrapper, and lockfile.

**Tool provisioning**
- **TR-1 (M).** All CI tools are pinned binaries managed by `mise` from a central manifest; no ad-hoc `curl`/`wget` installers.
- **TR-2 (M).** Commit a version-pinned `mise` wrapper; no third-party setup action required.
- **TR-3 (M).** One tool per capability across quality, git hygiene, secret scan, SBOM, vuln/VEX, signing, verification, promotion.
- **TR-4 (M).** Locked install in every job against a multi-platform lockfile (`linux-x64`, `linux-arm64`, `macos-*`).
- **TR-5 (M).** Provenance-verify tool downloads during release jobs.
- **TR-6 (S).** Cache download archives keyed by lockfile hash; always re-verify on restore.
- **TR-7 (S).** Optional reproducible tool images built from the same manifest + lockfile.
- **TR-8 (C).** Checksum/signature-verified fallback for tools missing from `mise` registries.

**Versioning & updates**
- **VR-1 (M).** Manage manifests, lockfiles, SHA-pinned actions, and digest-pinned images via automated updates (Renovate).
- **VR-2 (M).** Fail PRs when manifests and lockfiles are out of sync.
- **VR-3 (M).** Automated pin-lint rejects floating action tags, `:latest`, un-digested images, and `releases/latest` downloads.
- **VR-4 (M).** Emit a machine-readable inventory of exact tool versions run per pipeline.
- **VR-5 (M).** Update by risk: immediate for security/pin/digest; weekly grouped for minor/patch; manual for major.
- **VR-6 (M).** Version the `mise` wrapper independently of the tools it manages.
- **VR-7 (S).** Propagate baseline releases to consumer PRs within 24 h via a dependency dashboard.

**Pipeline stages & gates**
- **PL-1 (M).** Strict order: quality/commit hygiene → secret scan → build/test → SBOM + vuln/VEX → sign/attest → smoke verify → publish (digest promotion).
- **PL-2 (M).** Secret-scan full history on pushes and the commit range on PRs; fail immediately.
- **PL-3 (M).** Delegate build/test/packaging to consumer tasks (`ci:build`, `ci:test`, …); no language-specific commands in the platform.
- **PL-4 (M).** Generate SBOMs in SPDX and CycloneDX for built targets.
- **PL-5 (M).** Configurable blocking vuln gate (default `high,critical`) against VEX + unfixed policy; upload SARIF.
- **PL-6 (S).** Non-blocking ecosystem advisory scan as a secondary signal.
- **PL-7 (M).** Sign and attest (SLSA/build provenance) only on protected branches and tags.
- **PL-8 (M).** In-run smoke verify plus an independent consumer verification workflow and trust policy.
- **PL-9 (M).** Push containers as `sha-<short>`; promote by validating/re-tagging that digest in-registry, no cross-run artifacts.
- **PL-10 (M).** Release the platform itself with signed semver tags and a changelog generated from Conventional Commits. Release automation is platform-only and optional; consumer application release management is out of scope.
- **PL-11 (S).** Upload run artifacts (`always`) with bounded retention.

**Consumer contract & onboarding**
- **CB-1 (M).** Versioned contract covering `ci:*` tasks, injected env vars, inputs/outputs, and required permissions/secrets.
- **CB-2 (M).** Validate the contract early; name the exact missing task/variable/config, never opaque shell errors.
- **CB-3 (M).** Docs: consumer onboarding and contract, Consumer Verification, and VEX Exemption workflow. The contract lives in [`docs/onboarding.md`](onboarding.md); no standalone `CONTRACT.md` is required.
- **CB-4 (M).** Onboard with a thin workflow, baseline-including `mise.toml`, committed wrapper, and generated lockfile.

## 4. Non-Goals / Out of Scope

- Replacing GitHub Actions as the execution engine.
- Language-specific linters, build adapters, or test runners inside the platform.
- A custom web dashboard, developer portal, or self-service UI.
- Multi-cloud runner infrastructure or custom VM orchestration.
- Fully air-gapped / offline runners in v1.0.0 (packaging must not preclude future support).
- Consumer application versioning and release management, including release-please or language-specific release tooling.
- Post-v1.0.0 enhancements: automated rollback, local dry-run CLI, flaky-test retry, license scanning, FinOps, audit-log export.

Related: ADRs — [`.agent/decisions/`](../.agent/decisions/) · Architecture — [`architecture.md`](architecture.md) · Consumer onboarding/contract — [`onboarding.md`](onboarding.md) · Delivery, acceptance & NFRs — [`delivery-and-acceptance.md`](delivery-and-acceptance.md) · Scope specs — `docs/scopes/0*-*.md`
