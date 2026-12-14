#!/usr/bin/env bats

load 'helpers'

setup() {
	setup_repo
	git -C "$REPO" commit --allow-empty -q -m "fixture"
	cd "$REPO"

	context="$REPO/context"
	mkdir -p "$context"
	printf 'FROM scratch\n' >"$context/Dockerfile"

	fake_bin="$(make_fake_docker)"

	export IMAGE_NAME="team/My-App"
	export IMAGE_CONTEXT="$context"
	export DOCKERFILE="$context/Dockerfile"
	export IMAGE_PLATFORM="linux/amd64"
	export IMAGE_TARGET=""
	export IMAGE_TAG="sha-abcdef123456"
	export GITHUB_REPOSITORY_OWNER="ExampleOrg"
	export GITHUB_REPOSITORY="exampleorg/repo"
	export GITHUB_ACTOR="actor"
	export GITHUB_TOKEN="secret-token"
	export GITHUB_EVENT_NAME="push"
	export PR_HEAD_REPO=""
	export DOCKER_BIN="$fake_bin/docker"
	export CRANE_BIN="$fake_bin/crane"
	export DOCKER_ARGS_FILE="$BATS_TEST_TMPDIR/docker-args"
	export CRANE_ARGS_FILE="$BATS_TEST_TMPDIR/crane-args"
	export DOCKER_LOGIN_STDIN="$BATS_TEST_TMPDIR/login-stdin"
	export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
	export GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/step-summary"
	: >"$DOCKER_ARGS_FILE"
	: >"$CRANE_ARGS_FILE"
	: >"$DOCKER_LOGIN_STDIN"
	: >"$GITHUB_OUTPUT"
	: >"$GITHUB_STEP_SUMMARY"
}

make_fake_docker() {
	local dir="$BATS_TEST_TMPDIR/fake-bin"
	mkdir -p "$dir"

	cat >"$dir/docker" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%q ' "$@" >>"$DOCKER_ARGS_FILE"
printf '\n' >>"$DOCKER_ARGS_FILE"

case "${1:-}" in
info)
	exit "${DOCKER_INFO_EXIT_CODE:-0}"
	;;
login)
	[[ "${2:-}" == "ghcr.io" ]] || {
		echo "unexpected login target: ${2:-}" >&2
		exit 1
	}
	cat >"$DOCKER_LOGIN_STDIN"
	exit "${DOCKER_LOGIN_EXIT_CODE:-0}"
	;;
build)
	exit "${DOCKER_BUILD_EXIT_CODE:-0}"
	;;
push)
	exit "${DOCKER_PUSH_EXIT_CODE:-0}"
	;;
*)
	echo "unexpected docker args: $*" >&2
	exit 1
	;;
esac
SH
	chmod +x "$dir/docker"

	cat >"$dir/crane" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%q ' "$@" >>"$CRANE_ARGS_FILE"
printf '\n' >>"$CRANE_ARGS_FILE"
printf '%s\n' "${CRANE_DIGEST:-sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
SH
	chmod +x "$dir/crane"

	printf '%s' "$dir"
}

@test "builds and pushes a sha-tagged image under the lowercase owner" {
	run bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"build-image: pushed ghcr.io/exampleorg/team/my-app:sha-abcdef123456"* ]]

	grep -Fq -- 'info' "$DOCKER_ARGS_FILE"
	grep -Fq -- 'login ghcr.io --username actor --password-stdin' "$DOCKER_ARGS_FILE"
	grep -Fq -- '--tag ghcr.io/exampleorg/team/my-app:sha-abcdef123456' "$DOCKER_ARGS_FILE"
	grep -Fq -- '--platform linux/amd64' "$DOCKER_ARGS_FILE"
	grep -Fq -- "$context" "$DOCKER_ARGS_FILE"
	grep -Fq -- 'push ghcr.io/exampleorg/team/my-app:sha-abcdef123456' "$DOCKER_ARGS_FILE"
	grep -Fq -- 'digest ghcr.io/exampleorg/team/my-app:sha-abcdef123456' "$CRANE_ARGS_FILE"
	! grep -Fq -- "secret-token" "$DOCKER_ARGS_FILE"
	[ "$(cat "$DOCKER_LOGIN_STDIN")" = "secret-token" ]
}

@test "writes image outputs and the job summary" {
	run bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 0 ]
	grep -qx 'has_image=true' "$GITHUB_OUTPUT"
	grep -qx 'image_ref=ghcr.io/exampleorg/team/my-app' "$GITHUB_OUTPUT"
	grep -qx 'image_tag=sha-abcdef123456' "$GITHUB_OUTPUT"
	grep -qx 'image_digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	[[ "$(cat "$GITHUB_STEP_SUMMARY")" == *'### Container image'* ]]
	[[ "$(cat "$GITHUB_STEP_SUMMARY")" == *'sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'* ]]
}

@test "passes an optional build target" {
	export IMAGE_TARGET="runtime"

	run bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- '--target runtime' "$DOCKER_ARGS_FILE"
}

@test "rejects an image path outside the owner namespace" {
	run env IMAGE_NAME="../evil" bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_NAME must be a lowercase image path"* ]]
}

@test "rejects a missing Dockerfile" {
	run env DOCKERFILE="$REPO/missing.Dockerfile" \
		bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Dockerfile"* ]]
}

@test "rejects an image context outside the repository" {
	outside="$BATS_TEST_TMPDIR/outside-context"
	mkdir -p "$outside"
	printf 'FROM scratch\n' >"$outside/Dockerfile"

	run env IMAGE_CONTEXT="$outside" \
		bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_CONTEXT must be inside the repository"* ]]
}

@test "rejects a Dockerfile outside the repository" {
	outside="$BATS_TEST_TMPDIR/outside"
	mkdir -p "$outside"
	printf 'FROM scratch\n' >"$outside/Dockerfile"

	run env DOCKERFILE="$outside/Dockerfile" IMAGE_CONTEXT="$REPO" \
		bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Dockerfile must be inside the repository"* ]]
}

@test "rejects multi-platform builds until they are implemented" {
	run env IMAGE_PLATFORM="linux/amd64,linux/arm64" \
		bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"exactly one platform"* ]]
}

@test "fails actionably for fork pull requests that cannot push" {
	run env GITHUB_EVENT_NAME="pull_request" PR_HEAD_REPO="fork/repo" \
		bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"fork pull requests cannot push to GHCR"* ]]
}

@test "fails actionably when Docker is unavailable" {
	run env DOCKER_BIN="$BATS_TEST_TMPDIR/no-docker" \
		bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Docker is required"* ]]
}

@test "fails actionably when the Docker daemon is unavailable" {
	run env DOCKER_INFO_EXIT_CODE=1 bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Docker daemon is not available"* ]]
}

@test "fails actionably when the token is missing" {
	run env GITHUB_TOKEN="" bash "$REPO_ROOT/scripts/build-image.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_TOKEN is required"* ]]
}
