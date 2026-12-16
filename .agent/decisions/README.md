# Architecture Decision Records

Authoritative record of accepted architecture and project-convention decisions for `ci-gates`. Read the relevant ADR before implementing a change; do not silently contradict an accepted ADR. To change a decision, propose an amendment or a superseding ADR first.

## Format

Each record uses: Title, Status (`Proposed` · `Accepted` · `Superseded` · `Deprecated`), Date, Context, Decision, Rationale, Consequences. One file per decision: `NNNN-kebab-title.md`.

## Index

| ADR | Title | Status |
|---|---|---|
| [0001](0001-reusable-entry-workflow.md) | Reusable entry workflow with modular stages | Accepted |
| [0002](0002-consumer-task-contract.md) | Consumer task contract over language detection | Accepted |
| [0003](0003-mise-managed-binaries.md) | mise-managed pinned binaries as the tool substrate | Accepted |
| [0004](0004-single-source-of-tool-truth.md) | Single source of tool truth; one tool per capability | Accepted |
| [0005](0005-immutability-and-digest-promotion.md) | Immutability gate and immutable digest promotion | Accepted |
| [0006](0006-two-level-trust-boundary.md) | Two-level trust boundary | Accepted |
| [0007](0007-trunk-based-least-privilege.md) | Trunk-based branching and least-privilege defaults | Accepted |
| [0008](0008-local-workflow-testing-with-act.md) | Local workflow testing with act | Accepted |
| [0009](0009-platform-release-separation.md) | Separate platform release from the consumer pipeline | Accepted |
| [0010](0010-vulnerability-gate-and-vex.md) | Vulnerability gate and OpenVEX policy | Accepted |
| [0011](0011-keyless-attestation-and-provenance.md) | Keyless attestation and SLSA provenance for container digests | Accepted |
| [0012](0012-in-run-verification-and-digest-promotion.md) | In-run verification and immutable digest promotion | Accepted |
| [0013](0013-independent-consumer-verification.md) | Independent consumer verification workflow and trust policy | Accepted |
| [0014](0014-fixture-consumers-and-self-test.md) | Fixture consumer repositories and self-test harness | Accepted |
| [0015](0015-permission-profile-entry-workflows.md) | Permission-profile entry workflows for reusable calls | Accepted |

## Open product decisions

| ID | Decision | Recommended direction | Target |
|---|---|---|---|
| D-1 | Consumer reference style: moving `@v1` tag vs full SHA | `@v1` for internal `ci-gates` (Renovate-friendly, tag-protected); full SHA mandatory for third-party actions | M1 |
| D-2 | Platform hosting: dedicated `ci-gates` repo vs org `.github` repo | Dedicated `ci-gates` repository for clean semver and self-testing | M1 |
| D-5 | Optional pre-baked tool images in v1 vs deferred | Design manifest cleanly from M1; ship pre-baked images only on offline/self-hosted demand | M4 |

## Known risks

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Required security tool missing from `mise` registry | Medium | Medium | Validate early; use `ubi:`/`github:` backends or checksum-verified fallback. |
| VEX exemption semantics misbehave vs scanner output | Medium | High | Validate against real SBOM fixtures in M2; enforce negative/positive tests. |
| Single primary scanner misses ecosystem advisories | High (accepted) | Medium | Pair with an advisory-only scanner on a distinct data source. |
| Multi-arch lockfile omits a platform | Medium | Medium | Standardize lock flags; test `x64` and `arm64` in CI. |
| Consumers override baseline pins and reintroduce drift | High | Medium | Emit per-run tool inventories; document language-only overrides; surface overrides. |
| Moving `@v1` tag targeted for compromise | Low | High | Protect release tags; require reviewer approval; support SHA pinning. |
| Strict default gate blocks unfixable base CVEs | Medium | Medium | Configurable threshold; `--ignore-unfixed`; Git-backed VEX workflow. |
| Keyless signing depends on GitHub OIDC and Sigstore services | Medium | High | Protected-ref gating; blocking failure; independent verification; document the public-good dependency. |
| Renovate lockfile updates blocked in restricted modes | Medium | Medium | Pin a `mise` version supporting safe-mode updates; document self-hosted runner needs. |
