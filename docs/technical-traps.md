# Known Technical Traps

Detailed notes for pitfalls that have caused incidents or near-misses. This
expands the summary in [`AGENTS.md`](../AGENTS.md) §9.

Each entry gives the symptom, the cause, and the fix. All fixes must preserve
gate verdicts; never weaken a gate to work around a trap.

## 1. Moving `@v1` tag vs immutable SHA

- **Symptom:** consumers pin `@v1`, but the tag can be moved to different code.
- **Cause:** a major tag is convenient semver but also a supply-chain target.
- **Fix:** protect release tags, publish full SHAs, and document SHA pinning as
  the stronger option. Never rewrite published tags.

## 2. Digest promotion assumes a build

- **Symptom:** release fails promoting `sha-<short>` because that digest does
  not exist.
- **Cause:** the release commit was not built — e.g. built on `develop` but
  tagged on `main`.
- **Fix:** build the exact release commit, or promote only digests that the
  build stage produced for that commit. Never rebuild during release.

## 3. VEX is not grep

- **Symptom:** the vuln gate passes an unexempted CVE, or rejects a valid one.
- **Cause:** exemption logic matches raw text instead of the scanner/SBOM model.
- **Fix:** validate exemption semantics against real scanner and SBOM output;
  require matching ID, component, status, and expiry; cover with positive and
  negative fixtures.

## 4. Multi-arch lockfile gaps

- **Symptom:** installs succeed on `linux-x64` but fail or drift on `arm64` or
  macOS.
- **Cause:** `mise.lock` was generated for only one platform.
- **Fix:** regenerate the lockfile for the full platform set (`linux-x64`,
  `linux-arm64`, `macos-*`); verify both architectures in CI before merging.

## 5. Tools missing from `mise` registries

- **Symptom:** a required tool cannot be resolved through `mise`.
- **Cause:** registry coverage gaps.
- **Fix:** use a checksum/signature-verified fallback only as a last resort, and
  record it in the manifest. Never fall back to an unverified download.

## 6. `pin-lint` regex pitfalls

- **Symptom:** a floating `@vN` slips through the pin gate.
- **Cause:** a `grep -v` allow-list excludes lines instead of validating them.
- **Fix:** actions require a full commit SHA; reusable workflows may use a
  protected major or three-component semver tag. Add negative fixtures for every
  floating form and never let a `grep -v` path bypass validation.

## 7. Appending to JSON

- **Symptom:** the run manifest (`ci-tools.json`) is corrupt or unparsable.
- **Cause:** writing `tool --version` output onto an existing `.json` file.
- **Fix:** build one JSON object (e.g. with `jq`) and write it once; validate it
  in a unit test.

## 8. Secrets in `run:` lines

- **Symptom:** a secret is exposed in logs or process arguments.
- **Cause:** interpolating `secrets.*` directly into a shell command.
- **Fix:** pass via `env:` and `--password-stdin`; redact logs; never echo
  tokens or full environments.

## 9. Shell permission splitting

- **Symptom:** an approved command is denied, or an unapproved one runs.
- **Cause:** reviewer allow-lists match per shell segment, so pipelines add
  commands (e.g. `... | head` needs `head` allowed too).
- **Fix:** keep commands simple, account for every segment, and review the full
  command, not just the first token.

## 10. Cache restore trust

- **Symptom:** a restored cache contains a different binary than the lockfile.
- **Cause:** trusting cache contents by key alone.
- **Fix:** key caches by lockfile hash and re-verify downloads on restore.

## 11. Timeouts and concurrency

- **Symptom:** stuck jobs or pile-ups on a busy ref.
- **Cause:** missing per-job timeouts or ref-scoped concurrency.
- **Fix:** set `timeout-minutes` per job and use ref-scoped `concurrency` so
  superseded PR runs cancel.

## 12. Overriding the mise bootstrap pin

- **Symptom:** `bin/mise` installs a mise release the repository did not pin.
- **Cause:** setting `MISE_VERSION` to a release other than the wrapper's
  committed default, bypassing the reviewed pin.
- **Fix:** leave `MISE_VERSION` unset in CI; the wrapper defaults to its pinned
  version and passes it to the installer. Review wrapper changes when
  regenerating with `mise generate install-script`.

## 13. act is not CI

- **Symptom:** `act` passes locally but required GitHub checks fail, or the
  reverse.
- **Cause:** act approximates GitHub contexts, permissions, secrets, OIDC,
  SARIF/CodeQL, and hosted-runner contents.
- **Fix:** use act only for fast YAML/event/shell feedback; keep CodeQL and
  supply-chain stages on GitHub, and never treat local success as required-check
  or trust evidence. See ADR-0008.

## 14. Extension-based shell discovery misses extensionless scripts

- **Symptom:** a shellcheck gate passes, but `bin/mise` or a script without a
  `.sh` suffix is never checked.
- **Cause:** discovery uses `*.sh` globs or editor language detection instead of
  the file's shebang.
- **Fix:** discover tracked files under `bin/` and `scripts/` by shell shebang
  and pass them to `shellcheck`. ShellCheck uses the shebang, so an extension is
  not required.

## 15. Release-please is not a consumer pipeline stage

- **Symptom:** the reusable pipeline inherits release-please, Conventional
  Commits, and a release configuration for every consumer.
- **Cause:** conflating the platform's own release lifecycle with consumer
  application release.
- **Fix:** end the shared pipeline at `publish`; keep platform self-release in a
  separate platform-only workflow. Consumers own application versioning and
  release. See ADR-0009.

## 16. Gitleaks staged scans are not history scans

- **Symptom:** the pre-commit hook passes, but CI finds a secret that is already
  committed.
- **Cause:** `gitleaks git --staged` scans only the index; it cannot see earlier
  commits, and hooks can be bypassed with `--no-verify`.
- **Fix:** treat the staged scan as fast local feedback, not the gate. The same
  `mise run secret-scan` task runs in CI with full history on pushes and the
  `base..head` commit range on pull requests. Keep `--redact` enabled so findings
  never print the secret value.

## 17. Lefthook commands drift from CI

- **Symptom:** pre-commit passes but CI fails on the same check, or the hook and
  CI enforce different flags.
- **Cause:** the hook defines its own command instead of invoking the canonical
  task, so the two copies drift.
- **Fix:** keep the command in a `mise` task and have lefthook and CI invoke it.
  `tests/scripts/lefthook-delegation.bats` rejects raw tool commands and
  references to missing tasks.

## 18. Nested stage workflows run from the wrong commit

- **Symptom:** a caller pins `pipeline.yml` at a SHA, but an internal stage runs
  from `main`, `v1`, or the caller repository.
- **Cause:** `./` in a called workflow resolves relative to the caller, and a
  hardcoded `@v1` decouples stage code from the pinned pipeline commit.
- **Fix:** call same-repository stages with `$/` and check out platform scripts
  with `job.workflow_repository` / `job.workflow_sha`. Allow `$/` in `pin-lint`.
  Actionlint 1.7.12 does not recognize these 2026 GitHub Actions features, so
  keep narrow per-file ignores in `.github/actionlint.yaml` and remove them when
  actionlint supports the syntax. `job.workflow_*` is not available on GHES.

## 19. Cocogitto panics without a git identity

- **Symptom:** `commit-lint` passes locally but fails on a clean runner with
  `config value 'user.name' was not found`.
- **Cause:** cocogitto 7.0.0 reads git config even in `--file` mode.
- **Fix:** run cocogitto with an isolated `HOME` containing a minimal
  `.gitconfig`; `tests/scripts/commit-lint.bats` covers a runner with no global
  identity.

## 20. Fork pull requests cannot push container images

- **Symptom:** a container fixture passes on a same-repository branch but fails
  in a fork PR while logging in or pushing to GHCR.
- **Cause:** fork PR tokens are read-only and cannot receive `packages: write`;
  a registry push is impossible without a separate credential.
- **Fix:** fail early with an actionable message. Use a same-repository branch or
  a non-container fixture for fork PRs. Do not add long-lived registry secrets
  just to make fork builds push.

## 21. Image builds do not share the build workspace

- **Symptom:** a Dockerfile that copies a binary generated by `ci:build` fails
  only in the image job.
- **Cause:** stages are separate jobs, and the image job deliberately does not
  run consumer tasks because it holds `packages: write`.
- **Fix:** make the Dockerfile self-contained, normally with a multi-stage build
  that compiles inside the image. Do not copy the privileged job's workspace
  into the registry job.

## 22. Docker is runner-provided; base images are not

- **Symptom:** a local container build succeeds but CI produces a different
  image, or a base image silently changes.
- **Cause:** the Docker Engine/BuildKit comes from the runner, while the image
  inputs come from the Dockerfile.
- **Fix:** pin base images by `@sha256` and let `pin-lint` reject floating tags.
  Treat `sha-<short>` as a convenience tag; use the registry digest for scan,
  attestation, and promotion. Multi-platform builds are a later increment.

Related ADRs: 0001, 0002, 0003, 0005, 0006, 0007, 0008, 0009.
