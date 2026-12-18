# Delivery Milestones & Acceptance

Supporting detail moved out of `docs/PRD.md`. The PRD states **what** and **why**; this document tracks **when** and **done**. Architecture decisions live in [`.agent/decisions/`](../.agent/decisions/).

## 1. Delivery Milestones

| Milestone | Scope | Key Deliverables | Exit Criteria |
|---|---|---|---|
| M1 — Foundation & Tool Substrate | Scopes 2, 3, 6 | Repo structure, `bin/mise` wrapper, `mise/ci.toml` baseline, multi-arch `mise.lock`, `pin-lint` + lock-check gates, Renovate config, initial consumer onboarding/contract doc (`docs/onboarding.md`) | Self-linting green; locked tools install deterministically on `x64` and `arm64`. |
| M2 — Modular Pipeline & Security Gates | Scopes 1, 4 | Entries `pipeline.yml` and `pipeline-noncontainer.yml`, modular stages (`quality`, `secret-scan`, `build`, `scan`), dual-format SBOM, VEX-aware blocking gate, generic build | Fixture app and container repos pass positive and negative gate tests. |
| M3 — Attestation, Trust Boundary & Promotion | Scopes 4, 5 | `attest`, in-run smoke `verify`, immutable digest `publish`, consumer `consumer-verify.yml` + guide, IAM/timeout/concurrency hardening | Release promotion by digest and independent external verification succeed. |
| M4 — Self-Test, Pilots & v1.0.0 Launch | All | Full self-test suite (app, single-image, multi-image, negatives), scope/onboarding docs, pilot onboarding, signed platform self-release `v1.0.0` + `@v1` with changelog | ≥ 2 pilot repos green at launch (≥ 5 adopted within 90 days); external maintainer onboards in ≤ 30 min; `v1.0.0` tagged. |

## 2. Release Readiness (v1.0.0 Definition of Done)

- [ ] All Must requirements across Scopes 1–6 implemented and linked to their scope specs (scope specs and clean/warm cross-architecture reproducibility evidence remain follow-up).
- [x] Self-test suite (incl. negative security/policy fixtures) passes on PRs and release tags (PR run `50326032849` at `5fb296e`; post-release run `50334194461` on `v1.0.0` after transient failure `50330926188`).
- [x] Lockfile sync, pin-lint, least-privilege IAM, and vulnerability gates enforced on `ci-gates` itself (self-CI quality, workflow-permission tests, and unit-tested gate scripts).
- [x] End-to-end digest promotion by the consumer pipeline and external consumer verification validated on a live tag (`single-image-e2e-20261218-001`, run `50190151125`).
- [x] Platform self-release produces signed `v1.0.0` and `@v1` tags without coupling to the consumer pipeline (release workflow run `50330835296`; both tags signed and resolve to `01abab3`; GitHub release published; post-release self-test passed on replacement dispatch `50334194461`).
- [ ] Pilot adoption on at least one non-container app repo and one container repo.
- [ ] Onboarding guide validated by an engineer outside Platform Engineering within 30 minutes.
- [ ] Rollback procedure (revert consumer pin to prior immutable tag) documented and rehearsed.

## 3. Core Validation Scenarios

| Scenario | Type | Expected Outcome |
|---|---|---|
| Minimal onboarded repo (`ci.yml` + `ci:*` tasks + lockfile) | E2E | Full PR pipeline passes and reports required checks. |
| Missing required `ci:*` task | Negative | Early contract check fails with explicit task name and onboarding/contract reference. |
| Out-of-sync `mise.toml` and `mise.lock` | Negative | Lockfile check fails before build/scan stages run. |
| Floating action tag, `:latest`, or `releases/latest` URL | Negative | Pin-lint gate fails immediately. |
| Leaked secret in PR commit | Negative | Secret scan fails the pipeline. |
| Unexempted HIGH/CRITICAL CVE | Negative | Security gate fails and uploads SARIF. |
| Invalid or expired VEX statement for HIGH/CRITICAL CVE | Negative | Security gate fails; exemption rejected with an actionable error. |
| HIGH/CRITICAL CVE covered by valid VEX statement | Positive | Security gate passes and surfaces the exemption in the job summary. |
| Non-container app repo (`pipeline-noncontainer.yml`, minimal permissions) | E2E | Build/test/scan succeed; no image, attest, verify, or publish jobs run; no packages or id-token permissions required. |
| Multi-image / matrix repository | E2E | Matrix builds, scans, attests, and outputs digests per target. |
| Release from protected tag | E2E | `sha-<short>` digest promoted to the immutable semver version tag; consumers verify by digest; no rebuild. |
| Consumer verification of a released digest with pinned source/builder | E2E | Signature and SLSA provenance verify; optional release tag resolves to the digest. |
| Consumer verification with a mismatched source, builder, or tag digest | Negative | Verification fails with an actionable error; no success artifact. |
| Clean runner w/ warm cache & `arm64` | Portability | Locked install succeeds with identical `ci-tools.json` inventory. |

## 4. Non-functional requirements (v1.0.0)

Moved from the PRD; detailed requirements and traceability are owned by [`docs/security.md`](security.md).

| ID | Pri | Requirement |
|---|---|---|
| NFR-1 | M | `permissions: {}` at workflow root; minimal least-privilege grants per job. |
| NFR-2 | M | SHA-pin all third-party actions (≤ 5 glue actions) with version comments. |
| NFR-3 | M | Reference base/tool images by immutable `@sha256` digest. |
| NFR-4 | M | Disable persisted git credentials; prohibit unverified remote script execution. |
| NFR-5 | M | Per-job `timeout-minutes`; ref-scoped `concurrency` cancelling superseded PR runs. |
| NFR-6 | M | Reproducible locked tools and deterministic gate outcomes across clean runners and warm caches. |
| NFR-7 | S | GitHub-hosted and self-hosted Linux runners on `amd64` and `arm64`. |
| NFR-8 | S | PR latency p50 ≤ 10 min / p95 ≤ 20 min (excl. queue). |
| NFR-9 | S | Human-readable job summaries and a machine-readable run manifest per run. |
