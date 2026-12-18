# Platform Release

`ci-gates` releases the platform itself separately from consumer application
release. The consumer pipeline ends at immutable digest `publish`; it does not
call a release stage (ADR-0009).

## Workflow

`.github/workflows/release.yml` is a platform-only, manual `workflow_dispatch`
workflow. Dispatch it from `refs/heads/main` with a semver version such as
`1.0.0`:

1. Check out main and install the locked tool set.
2. Run `scripts/release-platform.sh` to validate the clean checked-out main
   commit, reject an existing or older version, and generate release notes from
   Conventional Commits with `cog changelog`.
3. Create SSH-signed annotated tags `vX.Y.Z` and the moving major tag `vX`, then
   push both atomically. Moving a major tag uses a lease and is allowed only
   when the previous major tag commit is an ancestor of the release commit.
4. Create the GitHub release for `vX.Y.Z` with the generated changelog as its
   notes (`gh release create --verify-tag`).
5. Dispatch `.github/workflows/self-test.yml` on the new release tag. A tag
   pushed with `GITHUB_TOKEN` does not trigger `push` workflows, so the
   post-release self-test dispatch is explicit.

The release job has only `contents: write`. A separate
`fixture-self-test` job has only `actions: write` and `contents: read` to
dispatch the tag self-test. The workflow is not reusable and is never called by
the consumer pipeline.

## Required secret

Configure the repository secret `PLATFORM_TAG_SIGNING_KEY` with an unencrypted
OpenSSH private key used to sign annotated release tags. For example, generate
an ed25519 key offline, store the private key as the secret, and publish the
public key for tag verification:

```bash
ssh-keygen -t ed25519 -N "" -C "ci-gates release" -f ci-gates-release-signing-key
gh secret set PLATFORM_TAG_SIGNING_KEY --repo richardmoalic/ci-gates < ci-gates-release-signing-key
ssh-keygen -y -f ci-gates-release-signing-key
```

If the secret is absent, the release script fails before creating or pushing
tags. Live fixture execution also needs `CI_GATES_FIXTURES_TOKEN`; when it is
absent, the dispatched self-test emits a notice and skips live steps rather
than reporting a live pass.

The public verification key and allowed-signers trust anchor are committed at
`docs/ci-gates-release-signing-key.pub` and
`docs/ci-gates-release-allowed-signers` (fingerprint
`ED25519 SHA256:0uYBQ8f3A4r/I6exaq/11jxsxKuJASNkHsKx4N8te2M`). Never commit the
private key; `.gitignore` excludes the
`ci-gates-release-signing-key` private-key filename. To rotate the release key,
add the new public key and allowed-signers entry in a reviewed PR while
retaining old public keys and fingerprints so historical tags remain
verifiable.

`CI_GATES_FIXTURES_TOKEN` is scoped only to `richardmoalic/ci-gates-fixtures`
with `contents: write`, `pull_requests: write`, `actions: write`, and
`workflows: write`, plus metadata read. It must expire within 90 days and is
rotated at least every 90 days, and immediately on suspected exposure or
scope/ownership change; see [`docs/security.md`](security.md).

## Verify a release

```bash
git fetch --tags origin
git -c gpg.format=ssh \
  -c gpg.ssh.allowedSignersFile="$PWD/docs/ci-gates-release-allowed-signers" \
  tag -v v1.0.0
git -c gpg.format=ssh \
  -c gpg.ssh.allowedSignersFile="$PWD/docs/ci-gates-release-allowed-signers" \
  tag -v v1
gh release view v1.0.0 --repo richardmoalic/ci-gates
gh run list --repo richardmoalic/ci-gates --workflow self-test.yml --event workflow_dispatch
```

## Released versions

### v1.0.0 (2026-12-18)

- Release workflow run `50330835296` on `main` created and pushed the signed
  annotated tags `v1.0.0` and moving `v1`; both resolve to
  `01abab37609d4263ccfd7278e4619d88f4bb7d78`.
- The tag signature verifies against the release public key with fingerprint
  `ED25519 SHA256:0uYBQ8f3A4r/I6exaq/11jxsxKuJASNkHsKx4N8te2M`, and the GitHub
  release is published at
  <https://github.com/richardmoalic/ci-gates/releases/tag/v1.0.0>.
- The workflow explicitly dispatched post-release self-test run `50330926188` on
  `v1.0.0`. It failed in `negative-consumer-verify`'s image job due to a
  transient upstream `git-upload-pack` HTTP 403, not a gate verdict. Because E2E
  tags are write-once, recovery used a new `workflow_dispatch` on `v1.0.0`:
  run `50334194461` passed all ten fixtures.
- Fixture promotion then moved all ten canonical branches to `?ref=v1`/`@v1`
  through fixture PRs #63–#72, and fixture metadata PR #73 marked them `active`
  and moved the metadata baseline include to `?ref=v1`.

## Recovery

- A pre-existing `vX.Y.Z` tag is rejected; release tags are immutable. Bump the
  version instead of deleting or overwriting a published tag.
- A moving major tag is rejected if it is not an ancestor of the new release
  commit, and the atomic push lease fails if another release moved it during the
  run.
- If GitHub release creation fails after the atomic tag push succeeds, the tags
  remain published and the workflow reports the failure explicitly. Create or
  repair the release for that tag manually; do not delete the immutable version
  tag.
