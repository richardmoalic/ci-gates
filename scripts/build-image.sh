#!/usr/bin/env bash
set -euo pipefail

fail() {
	printf '::error::%s\n' "$*" >&2
	exit 1
}

image_name="${IMAGE_NAME:-}"
[[ -n "$image_name" ]] || fail "IMAGE_NAME is empty; the container image step should not run."

docker_bin="${DOCKER_BIN:-docker}"
command -v "$docker_bin" >/dev/null 2>&1 ||
	fail "Docker is required for container builds and was not found. Use a runner with Docker available."

crane_bin="${CRANE_BIN:-crane}"
command -v "$crane_bin" >/dev/null 2>&1 ||
	fail "crane is required to read the pushed image digest; run this script through mise."

owner="${GITHUB_REPOSITORY_OWNER:-}"
[[ -n "$owner" ]] || fail "GITHUB_REPOSITORY_OWNER is required."
owner="$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')"

image_name="$(printf '%s' "$image_name" | tr '[:upper:]' '[:lower:]')"
if [[ ! "$image_name" =~ ^[a-z0-9]+([._-]+[a-z0-9]+)*(/[a-z0-9]+([._-]+[a-z0-9]+)*)*$ ]]; then
	fail "IMAGE_NAME must be a lowercase image path under ghcr.io/${owner}, for example my-app or team/my-app; got '${image_name}'."
fi
image_ref="ghcr.io/${owner}/${image_name}"

repo_root="$(git rev-parse --show-toplevel 2>/dev/null)" ||
	fail "Container builds must run from a git checkout."
repo_root="$(cd "$repo_root" && pwd -P)"

platform="${IMAGE_PLATFORM:-linux/amd64}"
[[ -n "$platform" ]] || fail "IMAGE_PLATFORM must name exactly one platform."
if [[ "$platform" == *,* || "$platform" == *" "* ]]; then
	fail "IMAGE_PLATFORM must name exactly one platform; multi-platform builds are not implemented yet."
fi

context="${IMAGE_CONTEXT:-.}"
dockerfile="${DOCKERFILE:-Dockerfile}"
if [[ "$context" != /* ]]; then
	context="${repo_root}/${context}"
fi
context="$(cd "$context" 2>/dev/null && pwd -P)" ||
	fail "IMAGE_CONTEXT '${IMAGE_CONTEXT:-.}' is not a directory."
case "$context" in
"$repo_root" | "$repo_root"/*) ;;
*) fail "IMAGE_CONTEXT must be inside the repository (${repo_root})." ;;
esac

if [[ "$dockerfile" != /* ]]; then
	dockerfile="${repo_root}/${dockerfile}"
fi
dockerfile_dir="$(dirname "$dockerfile")"
dockerfile_dir="$(cd "$dockerfile_dir" 2>/dev/null && pwd -P)" ||
	fail "Dockerfile '${DOCKERFILE:-Dockerfile}' was not found."
dockerfile="${dockerfile_dir}/$(basename "$dockerfile")"
case "$dockerfile" in
"$repo_root"/*) ;;
*) fail "Dockerfile must be inside the repository (${repo_root})." ;;
esac
[[ -f "$dockerfile" ]] || fail "Dockerfile '${DOCKERFILE:-Dockerfile}' was not found."

target="${IMAGE_TARGET:-}"

if [[ -n "${IMAGE_TAG:-}" ]]; then
	tag="$IMAGE_TAG"
else
	tag="sha-$(git -C "$repo_root" rev-parse --short=12 HEAD)"
fi
if [[ ! "$tag" =~ ^sha-[0-9a-f]{7,40}$ ]]; then
	fail "IMAGE_TAG must be sha-<7-40 lowercase hex characters>; got '${tag}'."
fi

token="${GITHUB_TOKEN:-}"
[[ -n "$token" ]] || fail "GITHUB_TOKEN is required to push to GHCR."
actor="${GITHUB_ACTOR:-}"
[[ -n "$actor" ]] || fail "GITHUB_ACTOR is required to authenticate to GHCR."

if [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" && -n "${PR_HEAD_REPO:-}" &&
	"${PR_HEAD_REPO}" != "${GITHUB_REPOSITORY:-}" ]]; then
	fail "Container builds from fork pull requests cannot push to GHCR. Use a same-repository branch, or set image_name to an empty string for fork PR workflows."
fi

"$docker_bin" info >/dev/null 2>&1 ||
	fail "The Docker daemon is not available. Container builds require a Docker-capable runner."

docker_config="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-docker.XXXXXX")"
trap 'rm -rf "$docker_config"' EXIT
export DOCKER_CONFIG="$docker_config"
export DOCKER_BUILDKIT=1

if ! printf '%s' "$token" |
	"$docker_bin" login ghcr.io --username "$actor" --password-stdin >/dev/null 2>&1; then
	fail "Docker login to ghcr.io failed. Ensure the workflow grants packages: write and the repository allows write tokens for this event."
fi

revision="$(git -C "$repo_root" rev-parse HEAD 2>/dev/null)" ||
	fail "Could not resolve HEAD; container builds must run from a git checkout."
build_args=(
	build
	--file "$dockerfile"
	--tag "$image_ref:$tag"
	--platform "$platform"
	--label "org.opencontainers.image.revision=${revision}"
)
if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
	build_args+=(--label "org.opencontainers.image.source=https://github.com/${GITHUB_REPOSITORY}")
fi
if [[ -n "$target" ]]; then
	build_args+=(--target "$target")
fi
"$docker_bin" "${build_args[@]}" "$context"

if ! "$docker_bin" push "$image_ref:$tag"; then
	fail "Failed to push ${image_ref}:${tag} to GHCR. Ensure the workflow grants packages: write and the repository allows write tokens for this event."
fi

digest="$("$crane_bin" digest "$image_ref:$tag" 2>/dev/null)" ||
	fail "Could not read the pushed digest for ${image_ref}:${tag}."
digest="$(printf '%s' "$digest" | tail -n1 | tr -d '[:space:]')"
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] ||
	fail "crane returned an unexpected digest '${digest}' for ${image_ref}:${tag}."

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
	{
		printf 'has_image=true\n'
		printf 'image_ref=%s\n' "$image_ref"
		printf 'image_tag=%s\n' "$tag"
		printf 'image_digest=%s\n' "$digest"
	} >>"$GITHUB_OUTPUT"
fi

if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
	{
		printf '### Container image\n\n'
		printf -- "- Reference: \`%s\`\n" "$image_ref"
		printf -- "- Tag: \`%s\`\n" "$tag"
		printf -- "- Digest: \`%s\`\n" "$digest"
	} >>"$GITHUB_STEP_SUMMARY"
fi

printf 'build-image: pushed %s:%s (%s)\n' "$image_ref" "$tag" "$digest"
