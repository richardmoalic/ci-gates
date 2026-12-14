#!/usr/bin/env bash
set -euo pipefail
umask 077

image_ref="${IMAGE_REF:-}"
image_digest="${IMAGE_DIGEST:-}"
target_tag="${TARGET_TAG:-}"
ref_protected="${REF_PROTECTED:-false}"

# A consumer mise.toml can add [env] variables. Remove registry configuration
# from the environment so the explicit command line is the only configuration.
# Keep the fake-tool controls used by the unit tests.
scrub_publish_environment() {
	local var
	while IFS= read -r var; do
		case "$var" in
		CRANE_ARGS_FILE | CRANE_STDIN_FILE | CRANE_LOGIN_EXIT_CODE | \
			CRANE_COPY_EXIT_CODE | CRANE_EXISTING_DIGEST | \
			CRANE_INSPECT_ERROR | CRANE_RESOLVED_DIGEST | CRANE_PROMOTED_MARKER) ;;
		COSIGN_* | SIGSTORE_* | TUF_* | CRANE_*) unset "$var" ;;
		esac
	done < <(compgen -e || true)
}
scrub_publish_environment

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
		fail "$label is required; run publish through mise"
	fi
}

[[ "$ref_protected" == "true" ]] ||
	fail "Publishing is only allowed on protected tags (REF_PROTECTED=true)."
github_ref="${GITHUB_REF:-}"
[[ "$github_ref" =~ ^refs/tags/.+$ ]] ||
	fail "Publishing requires a Git tag ref, not: $github_ref"
github_ref_name="${GITHUB_REF_NAME:-}"
[[ -n "$github_ref_name" ]] || fail "GITHUB_REF_NAME is required."
[[ "$target_tag" == "$github_ref_name" ]] ||
	fail "TARGET_TAG must match the protected Git tag ($github_ref_name), not: $target_tag"

if [[ ! "$target_tag" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$ ]]; then
	fail "TARGET_TAG must be a valid OCI tag without a registry or digest: $target_tag"
fi
if [[ "${target_tag,,}" == "latest" ]]; then
	fail "TARGET_TAG must be an immutable version tag, not latest."
fi
if [[ "$target_tag" == sha-* ]]; then
	fail "TARGET_TAG must not reuse the sha-<short> build tag convention: $target_tag"
fi

[[ -n "$image_ref" && -n "$image_digest" ]] ||
	fail "IMAGE_REF and IMAGE_DIGEST are required together."
if [[ "$image_ref" == *"@"* || "$image_ref" == *":"* ]]; then
	fail "IMAGE_REF must not contain a tag or digest: $image_ref"
fi
if [[ ! "$image_digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
	fail "IMAGE_DIGEST must be a sha256 digest: $image_digest"
fi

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

image="${image_ref}@${image_digest}"
target_ref="${image_ref}:${target_tag}"

require_tool jq jq
require_tool crane crane

if [[ -n "${PUBLISH_OUTPUT_DIR:-}" ]]; then
	mkdir -p "$PUBLISH_OUTPUT_DIR"
	output_dir="$(cd "$PUBLISH_OUTPUT_DIR" && pwd -P)"
elif [[ -n "${RUNNER_TEMP:-}" ]]; then
	output_dir="$RUNNER_TEMP/publish-output"
	mkdir -p "$output_dir"
else
	output_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-publish.XXXXXX")"
fi

report_file="$output_dir/publish.json"
summary_file="$output_dir/summary.md"
rm -f "$report_file" "$summary_file"

docker_config=""
cleanup() {
	if [[ -n "$docker_config" ]]; then
		rm -rf "$docker_config"
	fi
}
trap cleanup EXIT

setup_registry_auth() {
	[[ -n "$github_token" ]] ||
		fail "GITHUB_TOKEN is required to promote images in GHCR."
	[[ -n "$github_actor" ]] ||
		fail "GITHUB_ACTOR is required to authenticate to GHCR."
	[[ -n "$docker_config" ]] || {
		docker_config="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-gates-publish-docker.XXXXXX")" ||
			fail "Could not create a temporary Docker config for publishing."
		export DOCKER_CONFIG="$docker_config"
	}

	if ! printf '%s' "$github_token" |
		crane auth login ghcr.io --username "$github_actor" --password-stdin >/dev/null 2>&1; then
		fail "Registry login to ghcr.io failed for publishing; ensure the workflow grants packages: write."
	fi
}

read_existing_tag_digest() {
	local output="$1"

	output="$(printf '%s\n' "$output" | tail -n1 | tr -d '[:space:]')"
	[[ "$output" =~ ^sha256:[0-9a-f]{64}$ ]] ||
		fail "Could not parse the existing digest for $target_ref: $output"
	printf '%s' "$output"
}

setup_registry_auth

existing_tag_digest=""
if existing_output="$(crane digest "$target_ref" 2>&1)"; then
	existing_tag_digest="$(read_existing_tag_digest "$existing_output")"
elif [[ "$existing_output" == *MANIFEST_UNKNOWN* || "$existing_output" == *NAME_UNKNOWN* ||
	"$existing_output" == *"manifest unknown"* || "$existing_output" == *"status code 404"* ||
	"$existing_output" == *"not found"* ]]; then
	existing_tag_digest=""
else
	fail "Could not inspect the existing tag $target_ref: $existing_output"
fi

mode="created"
if [[ -n "$existing_tag_digest" ]]; then
	if [[ "$existing_tag_digest" != "$image_digest" ]]; then
		fail "Tag $target_ref already points to $existing_tag_digest; refusing to overwrite it with $image_digest."
	fi
	mode="unchanged"
else
	# --no-clobber narrows the check-then-tag race. Pipeline concurrency
	# serializes same-ref releases, and the digest check below detects a clobber
	# after the fact. Use registry-side tag immutability where available.
	if ! crane copy "$image" "$target_ref" --no-clobber; then
		fail "Failed to promote $image to $target_ref; ensure the workflow grants packages: write."
	fi
fi

resolved_digest="$(crane digest "$target_ref" 2>/dev/null)" ||
	fail "Could not read back the promoted tag $target_ref."
resolved_digest="$(printf '%s\n' "$resolved_digest" | tail -n1 | tr -d '[:space:]')"
[[ "$resolved_digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
	fail "crane returned an unexpected digest '$resolved_digest' for $target_ref."
[[ "$resolved_digest" == "$image_digest" ]] ||
	fail "Promoted tag $target_ref resolves to $resolved_digest, expected $image_digest."

jq -n \
	--arg mode "$mode" \
	--arg image "$image" \
	--arg image_ref "$image_ref" \
	--arg image_digest "$image_digest" \
	--arg tag "$target_tag" \
	--arg published_ref "$target_ref" \
	--arg published_digest "$resolved_digest" \
	'{
		published: true,
		mode: $mode,
		image: $image,
		image_ref: $image_ref,
		image_digest: $image_digest,
		tag: $tag,
		published_ref: $published_ref,
		published_digest: $published_digest
	}' >"$report_file" ||
	fail "Could not write the publish report."

if [[ "$mode" == "unchanged" ]]; then
	promotion_text="already pointed at the digest; no rewrite"
else
	promotion_text="created from the verified digest; no rebuild"
fi

cat >"$summary_file" <<EOF
### Immutable digest promotion

- Published: \`$target_ref\`
- Digest: \`$image_digest\`
- Mode: $promotion_text
- Verification: repeated in this job before promotion
- Tag immutability: existing tags with a different digest are rejected
EOF

write_output published true
write_output publish_mode "$mode"
write_output image_ref "$image_ref"
write_output image_digest "$image_digest"
write_output published_ref "$target_ref"
write_output published_digest "$resolved_digest"
write_output published_tag "$target_tag"
write_output publish_artifact "publish-results"

printf 'publish: promoted %s to %s (%s)\n' "$image" "$target_ref" "$mode"
