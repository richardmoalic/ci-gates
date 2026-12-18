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

## 23. VEX expiry is not scanner-native

- **Symptom:** an old VEX document keeps suppressing a finding forever.
- **Cause:** OpenVEX carries a document timestamp but no standard expiry field,
  and scanners do not age documents for you.
- **Fix:** `scan.sh` validates the OpenVEX timestamp and rejects documents older
  than `vex_max_age_days` (default 365, maximum 36500) or dated in the future.
  Refresh the document timestamp when revalidating an exemption; do not lower
  the policy to make the gate pass.

## 24. Platform checkout enters the SBOM

- **Symptom:** Syft or Trivy reports packages from `.ci-gates` in a consumer
  scan, or the SBOM contains platform files.
- **Cause:** the scan job checks out ci-gates inside the consumer workspace to
  get `scan.sh`.
- **Fix:** copy the scan script to `RUNNER_TEMP` and remove `.ci-gates` before
  scanning. The default artifact output directory also lives outside the
  workspace so scanner output cannot scan itself.

## 25. `ci:scan-target` is not a build cache

- **Symptom:** the scan job cannot find `dist/` or another build output.
- **Cause:** the build stage runs in a different job and its workspace does not
  persist into the scan job.
- **Fix:** make `ci:scan-target` create or locate the target in the scan
  checkout, scan committed inputs, or add explicit same-run build artifact
  download support as a separate change. Do not assume cross-job workspace
  sharing.

## 26. SARIF upload is not available to fork PRs

- **Symptom:** `upload-sarif` fails with "Resource not accessible by
  integration" on a pull request from a fork.
- **Cause:** fork tokens are read-only and cannot receive
  `security-events: write`.
- **Fix:** keep the vulnerability gate in the scan job, upload SARIF only for
  same-repository runs, and retain `trivy.sarif` in the `scan-results` artifact
  for fork runs. Never skip the gate because upload is unavailable.

## 27. Scanner config discovery is a bypass

- **Symptom:** a consumer `.syft.yaml` or `.trivy.yaml` excludes components,
  changes severities, or loads extra ignore rules without appearing in the
  workflow.
- **Cause:** Syft and Trivy discover config files from the current directory by
  default. Running them at the repository root trusts consumer-controlled
  scanner configuration.
- **Fix:** run scanners from a temporary working directory outside the consumer
  workspace, pass Syft an explicit empty config, pass Trivy `--config ""` and
  `--ignore-policy ""`, scrub `SYFT_*`/`TRIVY_*` scanner environment variables,
  and keep `--ignorefile ""`. VEX remains the only exemption mechanism.

## 28. Consumer tasks share the scan job

- **Symptom:** a `ci:scan-target` implementation can modify the staged scan
  script, mise tool shims, or scanner binaries before the gate runs.
- **Cause:** consumer tasks and scanners execute as the same runner user in the
  same job. Config discovery and scanner environment variables are scrubbed,
  but arbitrary code can still tamper with tools or paths.
- **Fix:** treat the in-run scan as a smoke test under ADR-0006 and rely on
  independent verification for the trust boundary. Isolate target resolution
  and scanner execution or hash-verify tools before treating the in-run verdict
  as stronger than a smoke test.

## 29. Keyless signing on the wrong ref or with the wrong token

- **Symptom:** an unprotected PR or branch gets a signature that appears
  trusted, or cosign uses a consumer-supplied key/token/repository instead of
  the GitHub OIDC identity.
- **Cause:** signing is triggered on every ref, or consumer `mise.toml` `[env]`
  supplies `COSIGN_*`/`SIGSTORE_*`/`TUF_*` values. Keyless signing also silently
  degrades if the job lacks `id-token: write`.
- **Fix:** gate the pipeline and script on `github.ref_protected` /
  `REF_PROTECTED=true`, grant only `id-token: write` and `packages: write` to
  the attest job, force `--oidc-provider github-actions`, scrub signing
  environment variables, remove `GITHUB_TOKEN`/`GITHUB_ACTOR` before cosign
  runs, and authenticate GHCR through a temporary Docker config. Sign only
  `image_ref@sha256:<digest>`. Never add a long-lived cosign key or a
  consumer-provided Sigstore token to make signing work.

## 30. Publishing rewrites a release tag or promotes an unverified digest

- **Symptom:** a release tag points at an image that was never scanned, signed,
  or attested, or a published tag silently changes to a different digest.
- **Cause:** promotion trusts an input tag to resolve to the right digest,
  overwrites an existing version tag, or uses a caller-supplied "verified" flag
  without checking the signature and provenance itself.
- **Fix:** publish only on protected Git tags, require `TARGET_TAG` to equal the
  checked-out tag, re-run signature and SLSA verification inside the publish
  job, copy `image_ref@image_digest` with `crane copy --no-clobber`, fail if an
  existing tag resolves to a different digest, and require the promoted tag to
  resolve back to the verified digest. Consumers must protect release tags and
  never move a published tag.

## 31. Consumer verification trusts caller defaults for historical releases

- **Symptom:** a scheduled or manual audit verifies an old release against the
  current repository ref/commit instead of the release's source, or trusts an
  unreviewed ci-gates builder commit.
- **Cause:** `consumer-verify.yml` defaults the expected source repository, ref,
  commit, and event to the caller context, and the builder commit to the
  verification workflow's own commit. Those defaults are only correct when
  verifying the artifact built from the current caller run.
- **Fix:** for historical verification, pass the source repository/ref/commit/
  event and the exact ci-gates builder commit recorded in the release
  provenance. Always pass the immutable image digest; use `image_tag` only as an
  additional tag-to-digest check. Never verify `latest` or infer the digest from
  a mutable tag.

## 32. `mise exec` reapplies consumer environment over workflow env

- **Symptom:** a workflow sets `IMAGE_REF`, `GITHUB_*`, or another trust anchor
  in `env:`, but the script observes a different value from the consumer's
  `mise.toml`.
- **Cause:** `mise exec` applies `[env]` from the consumer configuration after
  the step environment, so a consumer-provided value can override the workflow's
  value.
- **Fix:** do not rely on step `env:` alone for verification or promotion
  anchors. Re-assert trusted values after `mise exec` (for example
  `./bin/mise exec -- env IMAGE_REF="$IMAGE_REF" ... bash script.sh`) or pass
  them as script arguments. Scrub configuration keys the script must own.

## 33. Multi-image matrix callers collide on artifacts and outputs

- **Symptom:** invoking `pipeline.yml` from a caller `strategy.matrix` cancels
  sibling legs on PRs or overwrites `scan-results` / `attest-results` /
  `verify-results` / `publish-results` artifacts.
- **Cause:** `pipeline.yml` originally keyed concurrency only on workflow + ref,
  and stage workflows still use fixed artifact names with `overwrite: true` and
  scalar pipeline outputs.
- **Fix:** `pipeline.yml` concurrency is scoped by `image_name` and
  `image_target`, and full `multi-image` fixture/matrix testing remains deferred
  until stage workflows support per-target artifact names and multi-target
  outputs.

## 34. Fixture self-test pitfalls (`ci-gates-fixtures`)

- **Symptom:** fixture E2E runs skip `publish`, fail to test PR changes, fail on
  repeated tag runs, or falsely report a negative fixture as passing.
- **Cause:** `workflow_dispatch` runs on branch refs (skipping `publish` and PR
  `BASE_SHA..HEAD_SHA` checks), `publish.sh` rejects overwriting a static tag,
  `@v1` pins execute released code rather than the PR under test, private
  repos on GitHub Free evaluate `github.ref_protected` as `false`, and checking
  only overall workflow failure hides upstream `quality` errors.
- **Fix:** host fixtures in a separate public repo with wildcard rulesets
  covering ephemeral SHA-pinned branches (`@<ci-gates-sha>`), push a fresh
  protected E2E tag per run (`single-image-e2e-*`), include a PR-triggered
  fixture check, and assert per-job conclusions against a fixture manifest. See
  ADR-0014.

## 35. Reusable quality workflow lints GitHub's synthetic merge commit

- **Symptom:** a consumer PR fails `commit-lint` with a message like
  `Merge <sha> into <sha>` even though every PR commit follows Conventional
  Commits.
- **Cause:** `actions/checkout` in a `pull_request` run defaults to the merge
  ref, and `quality.yml` lints `base..HEAD`; the synthetic merge commit is
  included in that range.
- **Fix:** check out `github.event.pull_request.head.sha || github.sha` in
  `quality.yml`, and pass the same expression as `HEAD_SHA` to `commit-lint.sh`
  so it evaluates the real PR commits. `tests/scripts/commit-lint.bats` covers a
  merge commit at `HEAD` with a valid `HEAD_SHA` range.

## 36. Reusable workflow caller permissions are a startup ceiling

- **Symptom:** a non-container consumer granting only `actions: read`,
  `contents: read`, and `security-events: write` gets a `startup_failure` with
  no jobs, even though image/attest/publish would be skipped.
- **Cause:** GitHub validates every nested reusable-workflow job permission
  against the caller job's `permissions` block at startup; `if:` guards do not
  relax the ceiling. Container stages request `packages: write/read` and
  `id-token: write`, and the shared scan stage requests `packages: read`.
- **Fix:** use `pipeline-noncontainer.yml` with `scan-noncontainer.yml` for
  minimal-permission consumers, and keep `pipeline.yml` for container
  consumers. Never grant unused registry or OIDC scopes to satisfy startup
  validation. See ADR-0015 and `tests/scripts/workflow-permissions.bats`.

## 37. Syft rejects leading-dot source exclusion patterns

- **Symptom:** non-container scans fail with `syft failed to generate SPDX and
  CycloneDX SBOMs`; the container scan path passes.
- **Cause:** Syft 1.57 validates exclusion patterns and requires them to start
  with `./`, `*/`, or `**/`. The old `.git/**` and `.ci-gates/**` patterns made
  every path scan fail before producing SBOMs.
- **Fix:** use `**/.git/**` and `**/.ci-gates/**` for path scans; keep the
  patterns asserted in `tests/scripts/scan.bats`. Do not remove exclusions so
  `.git` or the staged platform checkout leaks into the SBOM.

## 38. Self-test harness misreports live coverage

- **Symptom:** live E2E reports success without exercising protected
  publication or PR-range checks, or a fork PR tries to push fixture refs and
  fails.
- **Cause:** missing fixture credentials were allowed to run as a pass, fork PR
  jobs attempted remote writes, PRs targeted a canonical fixture branch so the
  fixture leak was outside `BASE_SHA..HEAD_SHA`, or a failed assertion leaked
  PRs/branches; deleting/reusing E2E tags also masks write-once failures.
- **Fix:** run `.github/workflows/self-test.yml` from `permissions: {}` with
  only `contents: read` on the fixture job; skip fork PR jobs; emit a notice and
  skip live steps when `CI_GATES_FIXTURES_TOKEN` is absent or expired; target PRs
  at the fixture repository's metadata `main` branch; verify run event/head SHA
  and exact manifest assertions; close PRs before deleting ephemeral branches;
  and retain unique `<fixture>-e2e-<run-id>` tags. Do not regenerate lockfiles for
  `negative-lock`/`negative-pin` fixtures, and treat dry-run/`act` output as a
  plan or smoke test only, never as live evidence.

## 39. Reusable workflow prefixes change GitHub job names

- **Symptom:** the self-test harness reports a missing consumer verification
  job even though `consumer-verify.yml` ran and passed, or misses an unexpected
  verification run.
- **Cause:** GitHub prefixes jobs from called workflows with the caller job
  name. A fixture job named `verify` calling `consumer-verify.yml`'s `verify`
  job reports `verify / verify`, while pipeline stages report `ci / <stage>`
  or `ci / <stage> / <stage>`.
- **Fix:** match consumer verification as exact `verify` or names starting with
  `verify / `, without matching the in-run `ci / verify / verify` stage. Keep
  assertion tests on realistic prefixed job names.

## 40. Platform release tags with GITHUB_TOKEN do not trigger push workflows

- **Symptom:** a platform release creates `v1.0.0` and `v1`, but the
  `self-test.yml` push-tag workflow never starts; or a later changelog repeats
  commits from previous releases.
- **Cause:** GitHub suppresses workflows triggered by `GITHUB_TOKEN` pushes,
  except explicit `workflow_dispatch`/`repository_dispatch`; `cog changelog`
  without an explicit previous-tag range rescans older commits.
- **Fix:** release workflow uses `GITHUB_TOKEN` for tag push and explicitly
  dispatches `self-test.yml` on the new tag in a separate `actions: write` job.
  Pass `previous_semver_tag..commit` to `cog changelog` on later releases and
  tolerate only the pre-gate root commit on the first release. See
  `scripts/release-platform.sh`, `docs/release.md`, and
  `tests/scripts/release-platform.bats`.

## 41. Bare gitleaks history scans every ref

- **Symptom:** a deliberate synthetic secret on one fixture branch makes
  `secret-scan` fail on unrelated fixture branches and protected tags in the
  same repository.
- **Cause:** `actions/checkout` with `fetch-depth: 0` fetches every branch, and
  `gitleaks git` without `--log-opts` walks all refs in the clone, not just the
  checked-out commit's history.
- **Fix:** scope bare full-history scans to the checked-out commit with
  `--log-opts=HEAD`; keep explicit `BASE_SHA..HEAD_SHA` for pull requests and
  `--staged` for local hooks. Each branch's own push/PR still scans its history
  and fails on its own secret.

## 42. Pull-request fixture branches conflict with metadata `main`

- **Symptom:** the self-test creates a PR for `app` or another non-container
  fixture, but GitHub shows no `pull_request` run or leaves the PR
  `CONFLICTING`.
- **Cause:** the ephemeral branch was based on the canonical fixture branch,
  which diverged from metadata `main`; both branches own
  `.github/workflows/ci.yml` with different contents, so the PR cannot merge.
  GitHub suppresses `pull_request` workflow runs while the PR has a merge
  conflict.
- **Fix:** fetch metadata `main`, base PR-triggered ephemeral branches on it,
  overlay the fixture root (`git checkout <fixture-sha> -- .`) without deleting
  metadata-only files, apply the candidate pin rewrites, and commit once. The
  PR stays mergeable even if metadata docs advance during a long run, and the
  merge-ref workflow sees the fixture root; do not use `pull_request_target` or
  weaken protection to force a run.

Related ADRs: 0001, 0002, 0003, 0005, 0006, 0007, 0008, 0009, 0010, 0011, 0012,
0013, 0014, 0015.
