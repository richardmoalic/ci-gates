# ADR-0012: In-run verification and immutable digest promotion

- Status: Accepted
- Date: 2026-12-14

## Context

ADR-0006 requires a distinct in-run smoke check after signing and leaves the
real trust path to independent consumer verification. ADR-0005 requires release
publishing to promote the tested, signed, attested digest in the registry
without rebuilding or downloading cross-run artifacts. The implementation needs
concrete verification identity, provenance validation, and tag-promotion rules.

## Decision

Implement `verify` as a read-only smoke stage and `publish` as a protected-tag
digest promotion stage.

- `verify` pins the keyless certificate identity to the platform repository's
  `attest.yml` workflow path and the issuer to
  `https://token.actions.githubusercontent.com`. It also pins the caller
  repository, ref, commit, and event through the certificate's GitHub workflow
  claims. Only after those checks pass does it validate the SLSA v0.2 in-toto
  statement: subject digest, predicate type, exact builder commit, build type,
  source repository/ref/commit, and image parameter. The job has only
  `contents: read` and `packages: read`; it receives no `id-token` and writes a
  sanitized `verify-results` artifact.
- `publish` runs only on protected Git tags and promotes to that exact Git tag.
  It re-runs the same verification inside the publish job, refuses non-tag refs,
  rejects `latest` and `sha-*` target tags, and refuses to overwrite a tag
  pointing at a different digest. Re-promoting the same digest is an idempotent
  success. Promotion uses `crane copy --no-clobber` from
  `image_ref@image_digest` to `image_ref:<tag>` and then requires the target tag
  to resolve to the same digest. The job has only `contents: read` and
  `packages: write`; it runs no consumer tasks and has no `id-token: write`.
- Both stages authenticate GHCR through a temporary `DOCKER_CONFIG` populated
  with `crane auth login --password-stdin`, remove `GITHUB_TOKEN`/`GITHUB_ACTOR`
  before cosign runs, and scrub `COSIGN_*`/`SIGSTORE_*`/`TUF_*`/`CRANE_*`
  configuration inherited from consumer tasks.

## Rationale

Pinning the Fulcio certificate's workflow path, issuer, and caller claims is the
cryptographic proof of which workflow signed which repository/ref/commit;
predicate fields such as `builder.id` are claims checked after that proof,
including the exact platform commit. Re-verifying inside `publish` keeps the
stage safe if called independently and avoids trusting a caller-supplied
verified flag. Write-once tags with a post-promotion digest check make release
promotion auditable and idempotent without rebuilding the image.

## Consequences

- Consumers must trigger the pipeline on protected tag pushes or release events
  for publication to run; unprotected tags and branches skip publication.
- Tags are immutable once published: correcting a bad tag requires a new
  version and a documented rollback to a prior immutable tag.
- The Fulcio identity pattern trusts any ref of the platform's `attest.yml`
  workflow; the exact platform commit is enforced by the signed provenance
  `builder.id` claim. Consumers should pin the protected `@v1` tag or a full
  platform SHA and protect platform refs.
- Tag write-once is best-effort at the registry: `--no-clobber` narrows the
  check-then-tag race, pipeline concurrency serializes same-ref runs, and the
  post-promotion readback detects a clobber after the fact. Enable registry-side
  tag immutability where available and keep a single release publisher.
- In-run verification remains a smoke check. Independent consumer verification
  with a pinned trust policy is still required and is a separate increment.
- Live Sigstore/Fulcio/Rekor verification and GHCR promotion E2E remain release
  validation work; unit tests use faked tools.
