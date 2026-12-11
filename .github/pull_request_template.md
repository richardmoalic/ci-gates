# Pull Request

## Summary

<!-- What changes, and why? Link the relevant scope/ADR when applicable. -->

## Type of change

- [ ] `feat` — new capability
- [ ] `fix` — bug fix
- [ ] `ci` — pipeline/workflow change
- [ ] `docs` — documentation only
- [ ] `chore` — maintenance/config
- [ ] `security` — security hardening
- [ ] `test` — tests/fixtures only
- [ ] `refactor` — no behavior change

## Testing

<!-- Commands run and their result. Include negative/fixture coverage when a gate changes. -->

## Checklist

- [ ] Commits follow Conventional Commits and are signed
- [ ] `./bin/mise install --locked` succeeds
- [ ] `./bin/mise lock --check` passes
- [ ] Workflow actions are pinned to full commit SHAs (no floating tags)
- [ ] No `:latest`, undigested images, or `releases/latest` downloads
- [ ] No secrets, credentials, or sensitive data added
- [ ] Relevant docs/ADRs updated; security gates were not weakened
- [ ] Required status checks pass

## Related issues / context

<!-- Optional: issue links, rollout notes, or follow-up work. -->
