#!/usr/bin/env bash
set -euo pipefail
umask 077

image_ref="${IMAGE_REF:-}"
image_digest="${IMAGE_DIGEST:-}"
ref_protected="${REF_PROTECTED:-false}"

# A consumer mise.toml can add [env] variables. Remove signing configuration
# from the environment so the explicit command line is the only configuration.
# Keep the *_BIN overrides and fake-tool controls used by the unit tests.
scrub_signing_environment() {
	local var
	while IFS= read -r var; do
		case "$var" in
		COSIGN_ARGS_FILE | DOCKER_ARGS_FILE | DOCKER_STDIN_FILE | \
			COSIGN_SIGN_EXIT_CODE | COSIGN_ATTEST_EXIT_CODE) ;;
		COSIGN_* | SIGSTORE_* | TUF_*) unset "$var" ;;
		esac
	done < <(compgen -e || true)
}
scrub_signing_environment

# Capture the workflow token for registry login, then remove it from the
# environment before cosign runs. Credentials reach the registry through a
# temporary Docker config, never through cosign's environment.
github_token="${GITHUB_TOKEN:-}"
github_actor="${GITHUB_ACTOR:-}"
unset GITHUB_TOKEN GITHUB_ACTOR

github_output="${GITHUB_OUTPUT:-/dev/null}"
started_on="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

fail() {
	printf '::error::%s\n' "$*" >&2
	exit 1
}

write_output() {
	printf '%s=%s\n' "$1" "$2" >>"$github_output"
}

require_tool() {
	local bin="$1" label="$2"
	if ! command -v "$bin" >/dev/null 2>&1; then
		fail "$label is required; run attest through mise"
	fi
}

[[ "$ref_protected" == "true" ]] ||
	fail "Attestation is only allowed on protected branches and tags (REF_PROTECTED=true)."
[[ -n "$image_ref" && -n "$image_digest" ]] ||
	fail "IMAGE_REF and IMAGE_DIGEST are required together."
if [[ "$image_ref" == *"@"* || "$image_ref" == *":"* ]]; then
	fail "IMAGE_REF must not contain a tag or digest: $image_ref"
fi
if [[ ! "$image_digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
	fail "IMAGE_DIGEST must be a sha256 digest: $image_digest"
fi

github_sha="${GITHUB_SHA:-}"
[[ "$github_sha" =~ ^[0-9a-f]{40}$ ]] ||
	fail "GITHUB_SHA must be a 40-character lowercase git SHA: $github_sha"
require_tool git git
head_sha="$(git rev-parse HEAD 2>/dev/null)" ||
	fail "Attest must run inside a git checkout."
[[ "$head_sha" == "$github_sha" ]] ||
	fail "Checked-out HEAD ($head_sha) does not match GITHUB_SHA ($github_sha)."

repository="${GITHUB_REPOSITORY:-}"
[[ "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
	fail "GITHUB_REPOSITORY must be owner/repository: $repository"
owner="${GITHUB_REPOSITORY_OWNER:-${repository%%/*}}"
owner="$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')"
[[ "$owner" =~ ^[a-z0-9][a-z0-9-]*$ ]] ||
	fail "GITHUB_REPOSITORY_OWNER is not a valid GHCR owner: $owner"
image_repo_pattern="^ghcr\\.io/${owner}/[a-z0-9]+([._-]+[a-z0-9]+)*(/[a-z0-9]+([._-]+[a-z0-9]+)*)*$"
[[ "$image_ref" =~ $image_repo_pattern ]] ||
	fail "IMAGE_REF must be a lowercase GHCR image under ghcr.io/${owner}: $image_ref"

source_ref="${GITHUB_REF:-}"
[[ "$source_ref" =~ ^refs/(heads|tags)/.+$ ]] ||
	fail "Attestation requires a branch or tag ref, not: $source_ref"
workflow_ref="${GITHUB_WORKFLOW_REF:-}"
[[ -n "$workflow_ref" ]] || fail "GITHUB_WORKFLOW_REF is required."
run_id="${GITHUB_RUN_ID:-}"
[[ "$run_id" =~ ^[0-9]+$ ]] || fail "GITHUB_RUN_ID must be numeric: $run_id"
run_attempt="${GITHUB_RUN_ATTEMPT:-1}"
[[ "$run_attempt" =~ ^[0-9]+$ ]] ||
	fail "GITHUB_RUN_ATTEMPT must be numeric: $run_attempt"
event="${GITHUB_EVENT_NAME:-}"
[[ -n "$event" ]] || fail "GITHUB_EVENT_NAME is required."

platform_repository="${CI_GATES_REPOSITORY:-}"
[[ "$platform_repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
	fail "CI_GATES_REPOSITORY must be owner/repository: $platform_repository"
platform_sha="${CI_GATES_SHA:-}"
[[ "$platform_sha" =~ ^[0-9a-f]{40}$ ]] ||
	fail "CI_GATES_SHA must be a 40-character lowercase git SHA: $platform_sha"

server_url="${GITHUB_SERVER_URL:-https://github.com}"
server_url="${server_url%/}"
[[ "$server_url" =~ ^https?://[^/]+$ ]] ||
	fail "GITHUB_SERVER_URL must be an HTTP(S) origin: $server_url"

image="${image_ref}@${image_digest}"
source_uri="git+${server_url}/${repository}@${source_ref}"
platform_uri="git+${server_url}/${platform_repository}@${platform_sha}"
builder_id="${server_url}/${platform_repository}/.github/workflows/attest.yml@${platform_sha}"
build_type="${server_url}/${platform_repository}/build/v1"

require_tool jq jq
require_tool cosign cosign
require_tool docker Docker

if [[ -n "${ATTEST_OUTPUT_DIR:-}" ]]; then
	mkdir -p "$ATTEST_OUTPUT_DIR"
	output_dir="$(cd "$ATTEST_OUTPUT_DIR" && pwd -P)"
elif [[ -n "${RUNNER_TEMP:-}" ]]; then
	output_dir="$RUNNER_TEMP/attest-output"
	mkdir -p "$output_dir"
else
	output_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-attest.XXXXXX")"
fi

provenance_file="$output_dir/provenance.json"
summary_file="$output_dir/summary.md"
rm -f "$provenance_file" "$summary_file"

docker_config=""
cleanup() {
	if [[ -n "$docker_config" ]]; then
		rm -rf "$docker_config"
	fi
}
trap cleanup EXIT

setup_registry_auth() {
	[[ -n "$github_token" ]] ||
		fail "GITHUB_TOKEN is required to write signatures and attestations to GHCR."
	[[ -n "$github_actor" ]] ||
		fail "GITHUB_ACTOR is required to authenticate to GHCR."
	[[ -n "$docker_config" ]] || {
		docker_config="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-gates-attest-docker.XXXXXX")" ||
			fail "Could not create a temporary Docker config for attestation."
		export DOCKER_CONFIG="$docker_config"
	}

	if ! printf '%s' "$github_token" |
		docker login ghcr.io --username "$github_actor" --password-stdin >/dev/null 2>&1; then
		fail "Docker login to ghcr.io failed for attestation; ensure the workflow grants packages: write."
	fi
}

write_provenance() {
	local finished_on="$1"

	jq -n \
		--arg builder "$builder_id" \
		--arg build_type "$build_type" \
		--arg source_uri "$source_uri" \
		--arg source_digest "$github_sha" \
		--arg source_ref "$source_ref" \
		--arg workflow_ref "$workflow_ref" \
		--arg image "$image" \
		--arg repository "$repository" \
		--arg platform_repository "$platform_repository" \
		--arg platform_uri "$platform_uri" \
		--arg platform_sha "$platform_sha" \
		--arg run_id "$run_id" \
		--arg run_attempt "$run_attempt" \
		--arg event "$event" \
		--arg started_on "$started_on" \
		--arg finished_on "$finished_on" \
		--arg runner_os "${RUNNER_OS:-unknown}" \
		--arg runner_arch "${RUNNER_ARCH:-unknown}" \
		'{
			builder: {id: $builder},
			buildType: $build_type,
			invocation: {
				configSource: {
					uri: $source_uri,
					digest: {sha1: $source_digest},
					entryPoint: $workflow_ref
				},
				parameters: {
					image: $image,
					repository: $repository,
					ref: $source_ref,
					event: $event,
					runId: $run_id,
					runAttempt: $run_attempt
				},
				environment: {
					runnerOs: $runner_os,
					runnerArch: $runner_arch
				}
			},
			buildConfig: {
				platform: "ci-gates",
				platformRepository: $platform_repository,
				platformRevision: $platform_sha
			},
			metadata: {
				buildInvocationId: ($run_id + "-" + $run_attempt),
				buildStartedOn: $started_on,
				buildFinishedOn: $finished_on,
				completeness: {
					parameters: false,
					environment: false,
					materials: false
				},
				reproducible: false
			},
			materials: [
				{uri: $source_uri, digest: {sha1: $source_digest}},
				{uri: $platform_uri, digest: {sha1: $platform_sha}}
			]
		}' >"$provenance_file" ||
		fail "Could not write the SLSA provenance predicate."

	jq -e '
		type == "object" and
		(.builder.id | type == "string" and length > 0) and
		(.buildType | type == "string" and length > 0) and
		(.invocation.configSource.uri | type == "string" and length > 0) and
		(.materials | type == "array" and length == 2)
	' "$provenance_file" >/dev/null 2>&1 ||
		fail "Generated SLSA provenance is missing required fields."
}

write_summary() {
	cat >"$summary_file" <<EOF
### Attestation

- Image: \`$image\`
- Signature: keyless Sigstore (Fulcio/Rekor)
- Provenance: SLSA v0.2
- Builder: \`$builder_id\`
- Source: \`$repository\` at \`$source_ref\` (\`$github_sha\`)
- Provenance file: \`provenance.json\`
EOF
}

setup_registry_auth
write_provenance "$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if ! cosign sign --yes --oidc-provider github-actions --timeout 5m "$image"; then
	fail "cosign sign failed for $image; ensure the workflow grants id-token: write and packages: write."
fi

if ! cosign attest --yes --oidc-provider github-actions --timeout 5m \
	--predicate "$provenance_file" --type slsaprovenance "$image"; then
	fail "cosign attest failed for $image; the image is signed but provenance was not attached."
fi

write_summary
write_output has_attestation true
write_output image_ref "$image_ref"
write_output image_digest "$image_digest"
write_output signed_digest "$image"
write_output builder_id "$builder_id"
write_output builder_sha "$platform_sha"
write_output provenance_file "provenance.json"
write_output source_ref "$source_ref"
write_output source_digest "$github_sha"
write_output attestation_artifact "attest-results"

printf 'attest: signed %s and attached SLSA provenance\n' "$image"
