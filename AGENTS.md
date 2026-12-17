# AGENTS.md — ci-gates

## 1. Project Overview

`ci-gates` is a reusable, language-agnostic CI/CD and supply-chain security platform. Any repository adopts it with one thin workflow (~30 lines of YAML) plus a small standardized task set. The platform owns the shared 80% of delivery — repository hygiene, secret scanning, SBOM, vulnerability/VEX gating, signing and provenance, verification, and immutable release promotion — while each consumer owns only its language- and project-specific build, test, and optional lint/package logic.

The platform is versioned, self-testing product code. GitHub Actions is the execution engine; `mise` provides a single, locked, provenance-verified tool substrate.

### Core principles

| Principle | Meaning |
|---|---|
| Reuse over duplication | Shared pipeline and gates live once; consumers reference the platform's protected `@v1`, while third-party actions stay SHA-pinned. |
| Single source of tool truth | One baseline manifest + multi-arch lockfile; no hardcoded tool versions in consumer workflows. |
| Real gates, not warnings | Blocking gates fail deterministically on secrets, pin/policy violations, or unexempted HIGH/CRITICAL CVEs. |
| Bit-for-bit reproducibility | Local, PR, and release runners resolve identical locked tools across architectures. |
| Immutable promotion | Promote an already-built, attested image digest; never rebuild during release. |
| Language & topology independence | New language/monorepo/multi-image support needs only consumer tasks and inputs. |
| Verifiable trust boundary | In-run checks are smoke tests; independent consumer verification is the real trust path. |

## Scope (read before proposing any feature)

**In scope:** reusable permission-profile entry workflows and modular stage workflows; `mise`-managed tool provisioning; version/pin governance and automated updates; pipeline stages and security gates; least-privilege hardening; the consumer task/env contract and onboarding.

**Out of scope** (see `docs/PRD.md` §4): replacing GitHub Actions; in-platform language-specific linters/build adapters/test runners; a custom web dashboard/portal; multi-cloud runner orchestration; fully air-gapped runners in v1.0.0; post-v1 enhancements (rollback automation, local dry-run CLI, flaky-test retry, license scan, FinOps, audit-log export).

If a request falls out of scope, stop and confirm before implementing.

## Architecture Decision Records

ADRs in [`.agent/decisions/`](.agent/decisions/) are authoritative for accepted architecture and project-convention decisions. Read the relevant ADR before changing a subsystem; do not silently contradict one. To change a decision, propose an amendment or superseding ADR first.

| ADR | Decision |
|---|---|
| 0001 | Reusable entry workflow with modular stages |
| 0002 | Consumer task contract over language detection |
| 0003 | `mise`-managed pinned binaries as the tool substrate |
| 0004 | Single source of tool truth; one tool per capability |
| 0005 | Immutability gate and immutable digest promotion |
| 0006 | Two-level trust boundary |
| 0007 | Trunk-based branching and least-privilege defaults |
| 0008 | Local workflow testing with act |
| 0009 | Separate platform release from the consumer pipeline |
| 0010 | Vulnerability gate and OpenVEX policy |
| 0011 | Keyless attestation and SLSA provenance |
| 0012 | In-run verification and immutable digest promotion |
| 0013 | Independent consumer verification workflow and trust policy |
| 0014 | Fixture consumer repositories and self-test harness |
| 0015 | Permission-profile entry workflows for reusable calls |

---

## 2. Technology Stack

### Stack constraints

- **Execution engine:** GitHub Actions reusable workflows (`workflow_call`); no self-hosted orchestration layer.
- **Tool substrate:** `mise` via a committed, version-pinned `bin/mise` wrapper; tools resolved from the baseline manifest + `mise.lock`.
- **Config/workflow:** YAML, with Bash for glue scripts (pin-lint, lock-check, run manifest).
- **Registry:** OCI containers (GHCR) by `@sha256` digest; `crane` for in-registry promotion.
- **Security tooling:** SBOM (SPDX + CycloneDX), vulnerability + advisory scanners, VEX policy, `cosign`/Sigstore signing, SLSA/build provenance.
- **Automation:** Renovate for all versioned surfaces.
- **Release automation:** platform-only and optional; consumers own application release. Release-please is not a consumer pipeline stage.
- **No application runtime is baked in;** consumers provide runtimes and `ci:*` tasks.

Related ADRs: 0003, 0004.

---

## 3. Architecture

### Data flow

```text
consumer .github/workflows/ci.yml (thin, @v1)
  -> pipeline.yml (container entry; fixed stage order)
     quality -> secret-scan -> build -> image -> scan -> attest -> verify -> publish
  -> pipeline-noncontainer.yml (minimal-permission non-container entry)
     quality -> secret-scan -> build -> scan (scan-noncontainer.yml)
```

- **quality:** commit hygiene, lint, pin-lint, lock-check, contract check.
- **secret-scan:** full history; fail fast. **build:** `ci:build`/`ci:test`, optional container -> `sha-<short>`.
- **scan:** SBOM (SPDX+CycloneDX), vuln gate + VEX, SARIF. **attest:** sign digest + provenance (protected refs only).
- **verify:** in-run smoke check (`cosign verify` + SLSA statement validation under a pinned certificate identity). **publish:** validate + re-tag the digest on protected Git tags, no rebuild.

Every job installs locked tools first: `./bin/mise install --locked`.

### Architectural boundaries

- **Platform vs consumer:** platform owns stages/gates/tooling; consumers own `ci:*` logic and language runtimes.
- **Platform release vs consumer release:** platform self-release is a separate platform-only workflow; consumers own application versioning and release. The shared pipeline ends at `publish` (ADR-0009).
- **Build vs verification identity:** attestation runs in the build/release identity; independent verification uses a separate consumer workflow + trust policy.
- **Tool substrate vs workflows:** versions live only in the manifest/lockfile; workflows reference tools, never pin them inline.
- **Registry vs artifacts:** releases promote digests in the registry; cross-run artifact downloads are not a coupling mechanism.

### Repository layout (expected)

```text
bin/mise                 committed wrapper + pinned mise version
mise/ci.toml             baseline tool manifest (shared)
mise.toml                consumer config (includes baseline, ci:* tasks)
mise.lock                multi-arch lockfile (committed)
.github/workflows/       entry pipeline, reusable stages, self-CI/self-test, optional platform release
scripts/                 pin-lint, remote-exec-lint, secret-scan, commit-lint, build-image, scan, attest, contract-check, run-manifest
docs/                    PRD, architecture, onboarding/contract, security, testing, traps
.agent/decisions/        ADRs (authoritative)
```

Related ADRs: 0001, 0002, 0005, 0006, 0009.

---

## 4. Global Engineering Rules

These rules are mandatory.

1. **One source of tool truth.** Never hardcode tool versions; update the manifest and lockfile together.
2. **Pin everything immutable.** Third-party actions full-SHA (≤ 5 glue actions) with comments; images by `@sha256`; no `:latest`, floating tags, or `releases/latest`.
3. **No unverified remote execution.** No `curl | sh` / `wget | sh`; tools come from `mise`.
4. **No language branching.** Platform workflows never detect or special-case a language.
5. **Stable contracts.** Stage I/O and the consumer contract are public API; breaking changes require a new major.
6. **Deterministic gates.** Blocking gates fail on violation; never downgrade to warn-only to unblock.
7. **Least privilege.** Start from `permissions: {}`; minimal per-job grants; `persist-credentials: false`.
8. **Reproducible by default.** Identical locked tools and deterministic outcomes on clean runners and warm caches.
9. **Small, focused changes.** No unrelated refactoring; preserve behavior unless asked.
10. **Never weaken security or verdict integrity to make a test pass.**

Related ADRs: 0002, 0003, 0004, 0005, 0007.

---

## 5. Security Requirements

Security is a first-class requirement; the output is only as trustworthy as the weakest gate. Full detail: [`docs/security.md`](docs/security.md).

- Least-privilege IAM (`permissions: {}`, per-job grants, no persisted credentials).
- SHA-pinned actions; digest-pinned images; automated pin-lint gate.
- Full-history secret scanning on pushes; commit-range scanning on PRs; fail fast.
- SBOM (SPDX + CycloneDX); blocking vuln gate (default `high,critical`) with explicit, Git-tracked OpenVEX + `--ignore-unfixed` policy; SARIF upload.
- Signing and provenance attestation on protected branches/tags only.
- Two-level trust: in-run smoke check vs independent consumer verification.
- No secrets in shell; pass via `env:` + `--password-stdin`; redact logs.

Related ADRs: 0005, 0006, 0007, 0010, 0011.

---

## 6. Testing Requirements

Every significant feature includes tests. Full strategy: [`docs/testing.md`](docs/testing.md).

- Unit-test gate scripts (pin-lint, lock-check, run manifest, secret scan, commit lint, image build, scan/VEX gate) with positive and negative fixtures.
- The same `secret-scan` task backs the local hook (staged) and CI (full history or PR range); a fixture secret must fail both modes.
- `lefthook` is a trigger only: every hook command delegates to a `mise` task, enforced by a config test.
- Lint tracked shell scripts with `shellcheck`; discover them by shebang so extensionless wrappers are covered.
- Self-test on every change using fixture consumer repos (app, single-image, multi-image, negatives).
- Add a regression test for every bug fix where practical.
- Verify reproducibility on `linux-x64` and `linux-arm64`, clean runner and warm cache.

**Correctness dimensions:** security correctness (do the tools actually block/exempt?) and supply-chain integrity (is the published image the one tested, signed, and attested?).

**Regression prevention:** a gate is only fixed when a failing fixture proves it now fails/passes correctly.

Related ADRs: 0005, 0006, 0010, 0011.

---

## 7. Project Constraints and Architectural Decisions

- GitHub Actions is the only execution engine; attestation and platform self-release use GitHub-native primitives.
- Tools resolve only through the `mise` baseline manifest + multi-arch lockfile.
- The consumer interface stays ~30 lines of YAML.
- Releases promote immutable digests; no rebuilds, no cross-run artifact coupling.
- Platform self-release is separate from the consumer pipeline; consumer application release is out of scope.
- Cloud runner platforms and air-gapped operation are out of scope for v1.0.0.

See [`.agent/decisions/`](.agent/decisions/) for authoritative records and [`docs/PRD.md`](docs/PRD.md) for product scope.

---

## 8. Developer Commands

Commands are `mise` tasks run through the committed wrapper. (Greenfield: intended contract as tasks land.)

```bash
./bin/mise install --locked   # install pinned tools (all jobs)
./bin/mise tasks              # list available tasks
./bin/mise run ci:local:dry   # act dry-run of the self-CI workflow
./bin/mise run ci:local       # act run of the self-CI quality workflow
./bin/mise run ci:build       # consumer build
./bin/mise run ci:test        # consumer test
./bin/mise run ci:lint        # optional consumer lint
./bin/mise run pin-lint       # reject floating tags / :latest / undigested refs
./bin/mise run remote-exec-lint # reject curl/wget piped into a shell
./bin/mise run secret-scan    # scan full history for secrets; pass --staged locally
./bin/mise run run-manifest   # write ci-tools.json
./bin/mise run test:scripts   # unit-test gate scripts with bats
./bin/mise run lock-check     # manifest <-> mise.lock sync
./bin/mise run self-test      # platform self-test suite
./bin/mise lock               # regenerate the multi-arch lockfile
```

---

## 9. Known Technical Traps

Common pitfalls. Full list: [`docs/technical-traps.md`](docs/technical-traps.md).

- **Moving `@v1` tag vs SHA.** `@v1` is convenient but a supply-chain target; protect tags and support SHA pinning.
- **Digest promotion assumes a build.** Promoting `sha-<short>` fails if the release commit was not built (build on `develop`, tag on `main`).
- **VEX is not grep.** Validate exemption semantics against real scanner/SBOM output; enforce with negative and positive fixtures.
- **Multi-arch lockfile gaps.** Missing `arm64`/macOS platforms break reproducibility; verify both in CI.
- **pin-lint regex traps.** A `grep -v` allow-list can silently pass floating `@vN`; require a three-component tag or explicit allow-list.
- **Never append to JSON.** Writing `tool --version` onto a `.json` run manifest corrupts it; build one JSON object.
- **Secrets in `run:` lines.** Prefer `env:` + `--password-stdin` over interpolating `secrets.*`.
- **`mise exec` env override.** Consumer `mise.toml` `[env]` is applied after the step environment; re-assert trust anchors after `mise exec` instead of relying on workflow `env:` alone.
- **Gitleaks staged scans are not history scans.** `--staged` only covers the index; CI must scan full history or the PR commit range, and output must stay redacted.
- **Shell permission splitting.** Reviewer allow-lists match per shell segment; `... | head` needs `head` allowed.
- **act is not CI.** Local `act` success is not evidence of required-check or supply-chain behavior; keep CodeQL, attestation, publish, and platform self-release on GitHub.
- **Release-please is not a pipeline stage.** Keep platform self-release separate; never impose release-please on consumers.
- **Keyless signing needs protected refs and OIDC.** The attest job needs `id-token: write` and `packages: write`; never sign an unprotected ref or pass a consumer-supplied Sigstore token.
- **Nested stage refs.** Use `$/` so stage workflows resolve to the entry workflow's commit; actionlint 1.7.12 needs narrow `job.workflow_*` ignores.
- **Reusable-workflow permission ceiling.** Caller job permissions cap every nested callee at startup, even for skipped jobs; non-container entry workflows must not request `packages` or `id-token` (ADR-0015).
- **Container image permissions.** Keep `packages: write` in the isolated image job; fork PRs cannot push, and Dockerfiles must be self-contained because the image job does not run consumer tasks.

---

## 10. Documentation Index

Before modifying a subsystem, read its relevant documentation.

| Document | Purpose |
|---|---|
| [`docs/PRD.md`](docs/PRD.md) | Product scope: problem, goals/metrics, requirements, non-goals. |
| [`docs/architecture.md`](docs/architecture.md) | Implementation-level architecture, status, and boundaries. |
| [`docs/onboarding.md`](docs/onboarding.md) | Consumer contract, required tasks, and onboarding shape. |
| [`docs/delivery-and-acceptance.md`](docs/delivery-and-acceptance.md) | Milestones, Definition of Done, validation scenarios, NFRs. |
| [`.agent/decisions/`](.agent/decisions/) | Authoritative ADRs (how and why). |
| [`docs/security.md`](docs/security.md) | Detailed security requirements and trust model. |
| [`docs/consumer-verification.md`](docs/consumer-verification.md) | Independent consumer verification workflow, trust policy, and limitations. |
| [`docs/release.md`](docs/release.md) | Platform-only signed release workflow, required secrets, verification, and recovery. |
| [`docs/testing.md`](docs/testing.md) | Detailed testing strategy and fixtures. |
| [`docs/local-workflow-testing.md`](docs/local-workflow-testing.md) | Local `act` dry-run and workflow testing limits. |
| [`docs/technical-traps.md`](docs/technical-traps.md) | Detailed known traps and debugging notes. |
| `docs/scopes/0*-*.md` (planned) | Per-scope technical specifications. |

## 11. Skills

Whenever an agent hits the same non-trivial sequence or workaround 2+ times, log a 5-line note in `.agent/skill-candidates.md` (problem, exact commands/steps, edge cases).

Turn repeated candidates into a reusable skill/runbook, then remove the candidate reference from `.agent/skill-candidates.md`. Prefer an existing skill/runbook over re-deriving a sequence.

---

## 12. Planning

Planning state lives in the repository, not only the conversation. Branch-scoped planning files live under `.agent/branches/`, one per branch (e.g. `.agent/branches/agent-setup.md`).

| Artifact | Location | Contents | Purpose |
|---|---|---|---|
| `TODO.md` | Repo root, committed | Milestones + next backlog; under 80 lines | Priorities and backlog |
| Branch task list | `.agent/branches/<branch>.md` | Task checklist + history snapshot | In-progress / decided |
| Branch history cache | `.agent/branches/<branch>.md` (`## History snapshot`) | Scoped commit log, diff stats, `status` vs `main` | Avoid re-dumping raw history |

Rules: keep `TODO.md` under 80 lines (not a diary); list future milestones as one-liners and expand when active; create a branch task list only when the branch is created and snapshot at start/hand-off/before merge; refresh the history cache instead of re-running raw commands. Planning artifacts do not replace tests, ADRs, or documentation.

Delivery milestones and acceptance criteria: [`docs/delivery-and-acceptance.md`](docs/delivery-and-acceptance.md).

---

## 13. Instructions for AI Coding Agents

Before making changes: (1) read this file; (2) identify the subsystem; (3) read its guidelines and ADRs; (4) inspect the existing implementation; (5) preserve established architecture and naming.

While implementing: prefer small focused changes; avoid unnecessary dependencies; no unrelated refactoring; preserve existing functionality unless asked; explain important architectural decisions; add tests for new behavior; never weaken security or verdict integrity to make a test pass.

After implementation: run relevant tests; run linting when applicable; report changed files; report tests executed and remaining limitations.

If a requirement conflicts with a constraint, stop and explain the conflict rather than silently violating the architecture.

---

**Primary engineering objective:** Deliver a reproducible, auditable, gated supply chain for every consumer repository — the platform owns shared security stages, consumers own only language-specific build/test logic — and never weaken a gate to make a build pass.
