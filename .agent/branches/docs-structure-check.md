# Branch task list: docs-structure-check gate (DONE)

## Goal
Add a script-based `docs-structure-check` gate (mdsmith/tiredize-style required-structure validation) that blocks merge on missing required sections or exceeded line limits, wired into `ci.yml` (platform self-CI) and `quality.yml` (consumer stage, opt-in via schema).

## Tasks (all complete)
- [x] Write `scripts/docs-structure-check.sh` (schema-driven via `yq`; no new locked tool -> no lockfile change)
- [x] Write `docs-structure-schema.yaml` (ci-gates' own schema: H1 title required, max_file_length 500, max_section_length 200, exclude .agent/.opencode/.github)
- [x] Add `[tasks."docs:structure-check"]` to `mise.toml`
- [x] Wire step into `.github/workflows/ci.yml` (enforced on ci-gates docs)
- [x] Wire step into `.github/workflows/quality.yml` (consumer; skips when no schema)
- [x] Add lefthook pre-commit rule for *.md/*.rst
- [x] Add `tests/scripts/docs-structure-check.bats` (positive + negative fixtures)
- [x] Run shellcheck + bash -n on the new script; validate YAML/TOML; end-to-end fixture tests pass (10/10 via yq shim); ci-gates self-CI passes

## Validation
- shellcheck clean, bash -n clean on script + bats file
- ci.yml, quality.yml, lefthook.yaml, docs-structure-schema.yaml parse as YAML; mise.toml parses as TOML
- End-to-end against fixtures: compliant md/rst pass; missing title/overview, repeated title, out-of-order, file-too-long, section-too-long all exit 1; excluded paths skipped; no-schema skips (opt-in)
- ci-gates' own docs pass the real schema (max file 468<500, max section gap 170<200, one H1 each)

## Constraints honored
- mise not installed locally -> no new tool added to `mise/ci.toml`, `mise.lock` unchanged
- CI gates = pass/fail; consumer owns the schema ("how to write")
- Required sections missing -> exit 1 -> block merge; line limit exceeded -> exit 1 -> block merge
