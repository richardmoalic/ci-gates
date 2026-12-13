# Local Workflow Testing with act

`act` executes GitHub Actions workflow YAML locally in Docker. It is a developer
smoke test, not a substitute for GitHub Actions and not part of the trust path
([ADR-0008](../.agent/decisions/0008-local-workflow-testing-with-act.md)).

## Prerequisites

- Docker daemon running
- Locked tools installed:

  ```bash
  ./bin/mise install --locked
  ```

## Commands

```bash
./bin/mise run ci:local:list  # list jobs in the self-CI workflow
./bin/mise run ci:local:dry   # validate the workflow/event without running steps
./bin/mise run ci:local       # execute the quality workflow in Docker
```

The default event is `pull_request` and the default workflow is
`.github/workflows/ci.yml`.

`ci:local:dry` uses `act -n`; it is the cheapest check for YAML and event
mapping mistakes. `ci:local` actually runs the job steps in the runner
container. It mounts the git-ignored `.cache/act/mise` directory as the
container's mise data directory, so the first run seeds the cache and later
runs reuse it.

To force a clean container install:

```bash
rm -rf .cache/act/mise
```

## Supported scope

Supported:

- `.github/workflows/ci.yml` quality job
- workflow syntax and event mapping
- shell steps, mise installation, lockfile checks, spelling/YAML/actionlint
  checks, and commit-message validation

Not supported:

- `.github/workflows/codeql.yml` (CodeQL needs GitHub code-scanning/SARIF)
- secret scanning and SARIF upload services
- attestation, signing, registry promotion, publish, and platform self-release
- consumer verification workflows and GitHub OIDC

Do not use act to run untrusted fork or pull-request code. It executes workflow
steps locally in Docker and does not enforce GitHub's permission model.

## Runner image pin

`.actrc` maps the workflow runner labels to a digest-pinned
`catthehacker/ubuntu:act-24.04` image. Refresh it deliberately when needed:

```bash
docker buildx imagetools inspect catthehacker/ubuntu:act-24.04
```

Update both `ubuntu-24.04` and `ubuntu-latest` mappings in `.actrc` to the new
multi-architecture digest, then review the change like any other dependency.
Never replace the digest with `:latest`.

## Known limitations

- GitHub contexts, permissions, secrets, OIDC, and service containers are
  approximated or unavailable.
- CodeQL and other security-event uploads cannot run locally.
- Runner image contents may differ from GitHub-hosted runners.
- Docker architecture/emulation can make arm64 local runs slower.
- Local success does not satisfy required checks; GitHub CI remains
  authoritative.

## Troubleshooting

- **Cannot connect to Docker:** start Docker and retry; `act` needs the daemon.
- **Image pull failure:** verify network access and that the digest in `.actrc`
  still exists.
- **Architecture mismatch:** set `--container-architecture` for your host or use
  the native multi-arch image.
- **Action download failure:** act fetches actions from GitHub; offline mode is
  not configured.
- **Tool install is slow on first run:** expected; `ci:local` seeds
  `.cache/act/mise`. Later runs reuse it. Remove that directory to reset.
- **CodeQL fails:** expected; use GitHub Actions for `codeql.yml`.
