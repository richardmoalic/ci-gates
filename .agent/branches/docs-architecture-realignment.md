# docs/architecture-realignment — task list

## Scope

Document the revised architecture before implementation:

- separate platform self-release from the reusable consumer pipeline;
- end the pipeline at immutable digest `publish`;
- remove the standalone `CONTRACT.md` model in favor of onboarding/contract docs;
- defer release-please to an optional platform-only workflow.

## Tasks

- [x] Create branch from `main`
- [x] Add ADR-0009 for platform/consumer release separation
- [x] Amend ADR-0001's stage list and clarify ADR-0002's contract documentation
- [x] Add `docs/architecture.md` with planned vs implemented status
- [x] Add `docs/onboarding.md` as the consumer contract and onboarding reference
- [x] Update PRD, delivery/acceptance, security traceability, AGENTS, testing,
  local-workflow, and technical-traps references
- [x] Run documentation checks
- [x] Push and open PR #5

## History snapshot

- Base: `main` at `ef2e699` (`ci: add shellcheck gate for tracked shell scripts (#4)`)
- Branch: `docs/architecture-realignment`
- PR: [#5](https://github.com/richardmoalic/ci-gates/pull/5)
- Status: docs checks pass; awaiting review and required checks.
