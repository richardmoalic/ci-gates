#!/usr/bin/env bash
set -euo pipefail
umask 077

image_ref="${IMAGE_REF:-}"
image_digest="${IMAGE_DIGEST:-}"

# A consumer mise.toml can add [env] variables. Remove verification
# configuration from the environment so the explicit command line is the only
# configuration. Keep the fake-tool controls used by the unit tests.
scrub_verification_environment() {
	local var
	while IFS= read -r var; do
		case "$var" in
		COSIGN_ARGS_FILE | COSIGN_ATTESTATION_FILE | \
			COSIGN_VERIFY_EXIT_CODE | COSIGN_VERIFY_ATTESTATION_EXIT_CODE | \
			CRANE_ARGS_FILE | CRANE_STDIN_FILE | CRANE_LOGIN_EXIT_CODE) ;;
		COSIGN_* | SIGSTORE_* | TUF_* | CRANE_*) unset "$var" ;;
		esac
	done < <(compgen -e || true)
}
scrub_verification_environment

# Capture the workflow token for registry login, then remove it from the
# environment before cosign runs. Credentials reach the registry through a
# temporary Docker config, never through cosign's environment.
github_token="${GITHUB_TOKEN:-}"
github_actor="${GITHUB_ACTOR:-}"
unset GITHUB_TOKEN GITHUB_ACTOR

github_output="${GITHUB_OUTPUT:-/dev/null}"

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
		fail "$label is required; run verification through mise"
	fi
}

[[ -n "$image_ref" && -n "$image_digest" ]] ||
	fail "IMAGE_REF and IMAGE_DIGEST are required together."
if [[ "$image_ref" == *"@"* || "$image_ref" == *":"* ]]; then
	fail "IMAGE_REF must not contain a tag or digest: $image_ref"
fi
if [[ ! "$image_digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
	fail "IMAGE_DIGEST must be a sha256 digest: $image_digest"
fi
digest_hex="${image_digest#sha256:}"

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
	fail "Verification requires a branch or tag ref, not: $source_ref"
source_digest="${GITHUB_SHA:-}"
[[ "$source_digest" =~ ^[0-9a-f]{40}$ ]] ||
	fail "GITHUB_SHA must be a 40-character lowercase git SHA: $source_digest"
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
expected_builder="${server_url}/${platform_repository}/.github/workflows/attest.yml@${platform_sha}"
expected_build_type="${server_url}/${platform_repository}/build/v1"
expected_issuer="https://token.actions.githubusercontent.com"

# The Fulcio identity is the workflow path at the ref GitHub resolved for the
# reusable workflow. Pin the path and issuer, then pin the caller repository,
# ref, commit, and event through the certificate claims. The provenance builder
# claim below pins the exact platform commit.
escape_regex() {
	local input="$1" output="" char i
	for ((i = 0; i < ${#input}; i++)); do
		char="${input:i:1}"
		case "$char" in
		'.' | '+' | '*' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '$' | '|')
			output+="\\$char"
			;;
		*) output+="$char" ;;
		esac
	done
	printf '%s' "$output"
}
expected_identity_regexp="^$(escape_regex "$server_url")/$(escape_regex "$platform_repository")/\\.github/workflows/attest\\.yml@[^@]+$"

require_tool jq jq
require_tool cosign cosign
require_tool crane crane

if [[ -n "${VERIFY_OUTPUT_DIR:-}" ]]; then
	mkdir -p "$VERIFY_OUTPUT_DIR"
	output_dir="$(cd "$VERIFY_OUTPUT_DIR" && pwd -P)"
elif [[ -n "${RUNNER_TEMP:-}" ]]; then
	output_dir="$RUNNER_TEMP/verify-output"
	mkdir -p "$output_dir"
else
	output_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-verify.XXXXXX")"
fi

report_file="$output_dir/verification.json"
summary_file="$output_dir/summary.md"
rm -f "$report_file" "$summary_file"

tmp_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-gates-verify-tmp.XXXXXX")"
docker_config=""
cleanup() {
	rm -rf "$tmp_dir"
	if [[ -n "$docker_config" ]]; then
		rm -rf "$docker_config"
	fi
}
trap cleanup EXIT

setup_registry_auth() {
	[[ -n "$github_token" ]] ||
		fail "GITHUB_TOKEN is required to read signatures and attestations from GHCR."
	[[ -n "$github_actor" ]] ||
		fail "GITHUB_ACTOR is required to authenticate to GHCR."
	[[ -n "$docker_config" ]] || {
		docker_config="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-gates-verify-docker.XXXXXX")" ||
			fail "Could not create a temporary Docker config for verification."
		export DOCKER_CONFIG="$docker_config"
	}

	if ! printf '%s' "$github_token" |
		crane auth login ghcr.io --username "$github_actor" --password-stdin >/dev/null 2>&1; then
		fail "Registry login to ghcr.io failed for verification; ensure the workflow grants packages: read."
	fi
}

verify_signature() {
	local signature_file="$tmp_dir/signature.json"

	if ! cosign verify \
		--certificate-identity-regexp "$expected_identity_regexp" \
		--certificate-github-workflow-repository "$repository" \
		--certificate-github-workflow-ref "$source_ref" \
		--certificate-github-workflow-sha "$source_digest" \
		--certificate-github-workflow-trigger "$event" \
		--certificate-oidc-issuer "$expected_issuer" \
		--timeout 5m "$image" >"$signature_file"; then
		fail "cosign verify failed for $image; the signature is missing, invalid, or from an unexpected identity."
	fi
	jq -e . "$signature_file" >/dev/null 2>&1 ||
		fail "cosign verify returned no valid signature JSON for $image."
}

verify_provenance() {
	local attestation_file="$tmp_dir/attestations.jsonl"
	local line
	local matched="false"

	if ! cosign verify-attestation \
		--type slsaprovenance \
		--certificate-identity-regexp "$expected_identity_regexp" \
		--certificate-github-workflow-repository "$repository" \
		--certificate-github-workflow-ref "$source_ref" \
		--certificate-github-workflow-sha "$source_digest" \
		--certificate-github-workflow-trigger "$event" \
		--certificate-oidc-issuer "$expected_issuer" \
		--timeout 5m "$image" >"$attestation_file"; then
		fail "cosign verify-attestation failed for $image; SLSA provenance is missing, invalid, or from an unexpected identity."
	fi
	[[ -s "$attestation_file" ]] ||
		fail "cosign verify-attestation returned no attestations for $image."
	jq -e . "$attestation_file" >/dev/null 2>&1 ||
		fail "cosign verify-attestation returned no valid attestation JSON for $image."

	while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		if printf '%s' "$line" | jq -e \
			--arg image "$image" \
			--arg digest_hex "$digest_hex" \
			--arg builder "$expected_builder" \
			--arg build_type "$expected_build_type" \
			--arg source_uri "$source_uri" \
			--arg source_digest "$source_digest" '
				try (
					(.payload | @base64d | fromjson) as $statement |
					$statement.predicateType == "https://slsa.dev/provenance/v0.2" and
					(($statement.subject // []) | any(.[]; .digest.sha256 == $digest_hex)) and
					$statement.predicate.builder.id == $builder and
					$statement.predicate.buildType == $build_type and
					$statement.predicate.invocation.configSource.uri == $source_uri and
					$statement.predicate.invocation.configSource.digest.sha1 == $source_digest and
					$statement.predicate.invocation.parameters.image == $image
				) catch false
			' >/dev/null 2>&1; then
			matched="true"
			break
		fi
	done < <(jq -c 'if type == "array" then .[] else . end' "$attestation_file" 2>/dev/null)

	[[ "$matched" == "true" ]] ||
		fail "No SLSA v0.2 provenance matched the expected digest, source, builder, and build type for $image."
}

write_report() {
	jq -n \
		--arg image "$image" \
		--arg image_ref "$image_ref" \
		--arg image_digest "$image_digest" \
		--arg identity "$expected_identity_regexp" \
		--arg issuer "$expected_issuer" \
		--arg source_uri "$source_uri" \
		--arg source_ref "$source_ref" \
		--arg source_digest "$source_digest" \
		--arg builder "$expected_builder" \
		--arg build_type "$expected_build_type" \
		'{
			verified: true,
			image: $image,
			image_ref: $image_ref,
			image_digest: $image_digest,
			signature: {
				verified: true,
				certificate_identity: $identity,
				oidc_issuer: $issuer
			},
			provenance: {
				verified: true,
				predicate_type: "https://slsa.dev/provenance/v0.2",
				builder_id: $builder,
				build_type: $build_type,
				source_uri: $source_uri,
				source_ref: $source_ref,
				source_digest: $source_digest
			}
		}' >"$report_file" ||
		fail "Could not write the verification report."

	jq -e '
		.verified == true and
		.signature.verified == true and
		.provenance.verified == true
	' "$report_file" >/dev/null 2>&1 ||
		fail "Generated verification report is incomplete."
}

write_summary() {
	cat >"$summary_file" <<EOF
### In-run verification

- Image: \`$image\`
- Signature: verified keyless identity \`$expected_identity_regexp\`
- OIDC issuer: \`$expected_issuer\`
- Provenance: SLSA v0.2 verified for \`$source_uri\` at \`$source_digest\`
- Scope: smoke check only; independent consumer verification is still required
EOF
}

setup_registry_auth
verify_signature
verify_provenance
write_report
write_summary

write_output has_verification true
write_output image_ref "$image_ref"
write_output image_digest "$image_digest"
write_output verified_digest "$image"
write_output certificate_identity "$expected_identity_regexp"
write_output oidc_issuer "$expected_issuer"
write_output source_ref "$source_ref"
write_output source_digest "$source_digest"
write_output verification_artifact "verify-results"

printf 'verify: signature and SLSA provenance verified for %s\n' "$image"
