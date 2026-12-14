#!/usr/bin/env bats

load 'helpers'

setup() {
	cd "$BATS_TEST_TMPDIR"

	fake_bin="$(make_fake_publish_tools)"
	: >"$BATS_TEST_TMPDIR/crane-args"
	: >"$BATS_TEST_TMPDIR/crane-stdin"
	: >"$BATS_TEST_TMPDIR/github-output"

	export PATH="$fake_bin:$PATH"
	export CRANE_ARGS_FILE="$BATS_TEST_TMPDIR/crane-args"
	export CRANE_STDIN_FILE="$BATS_TEST_TMPDIR/crane-stdin"
	export CRANE_LOGIN_EXIT_CODE="0"
	export CRANE_COPY_EXIT_CODE="0"
	export CRANE_PROMOTED_MARKER="$BATS_TEST_TMPDIR/promoted-marker"

	export IMAGE_REF="ghcr.io/exampleorg/my-app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	export TARGET_TAG="v1.2.3"
	export REF_PROTECTED="true"
	export GITHUB_REPOSITORY_OWNER="ExampleOrg"
	export GITHUB_REPOSITORY="exampleorg/repo"
	export GITHUB_REF="refs/tags/v1.2.3"
	export GITHUB_REF_NAME="v1.2.3"
	export GITHUB_TOKEN="secret-token"
	export GITHUB_ACTOR="actor"
	export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
	export PUBLISH_OUTPUT_DIR="$BATS_TEST_TMPDIR/publish-output"
}

make_fake_publish_tools() {
	local dir="$BATS_TEST_TMPDIR/fake-bin"
	mkdir -p "$dir"

	cat >"$dir/crane" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%q ' "$@" >>"$CRANE_ARGS_FILE"
printf '\n' >>"$CRANE_ARGS_FILE"

case "${1:-}" in
auth)
	cat >"$CRANE_STDIN_FILE"
	exit "${CRANE_LOGIN_EXIT_CODE:-0}"
	;;
digest)
	if [ -f "${CRANE_PROMOTED_MARKER:-}" ]; then
		printf '%s\n' "${CRANE_RESOLVED_DIGEST:-$IMAGE_DIGEST}"
		exit 0
	fi
	if [ -n "${CRANE_INSPECT_ERROR:-}" ]; then
		printf '%s\n' "$CRANE_INSPECT_ERROR" >&2
		exit 1
	fi
	if [ -n "${CRANE_EXISTING_DIGEST:-}" ]; then
		printf '%s\n' "$CRANE_EXISTING_DIGEST"
		exit 0
	fi
	printf 'MANIFEST_UNKNOWN: manifest unknown\n' >&2
	exit 1
	;;
copy)
	touch "${CRANE_PROMOTED_MARKER}"
	exit "${CRANE_COPY_EXIT_CODE:-0}"
	;;
*)
	echo "unexpected crane command: ${1:-}" >&2
	exit 1
	;;
esac
SH
	chmod +x "$dir/crane"

	printf '%s' "$dir"
}

make_minimal_tool_path() {
	local dir="$BATS_TEST_TMPDIR/minimal-path"
	local tool

	mkdir -p "$dir"
	for tool in bash cat jq mkdir mktemp rm tail tr; do
		ln -s "$(command -v "$tool")" "$dir/$tool"
	done
	printf '%s' "$dir"
}

@test "promotes the verified digest to the release tag without rebuilding" {
	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"publish: promoted ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa to ghcr.io/exampleorg/my-app:v1.2.3 (created)"* ]]
	grep -Fq -- "copy ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa ghcr.io/exampleorg/my-app:v1.2.3 --no-clobber" "$CRANE_ARGS_FILE"
	grep -Fq -- "auth login ghcr.io --username actor --password-stdin" "$CRANE_ARGS_FILE"
	[ "$(cat "$CRANE_STDIN_FILE")" = "secret-token" ]
	grep -Fq -- "digest ghcr.io/exampleorg/my-app:v1.2.3" "$CRANE_ARGS_FILE"
}

@test "writes publish outputs, report, and summary" {
	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 0 ]
	grep -qx 'published=true' "$GITHUB_OUTPUT"
	grep -qx 'publish_mode=created' "$GITHUB_OUTPUT"
	grep -qx 'image_ref=ghcr.io/exampleorg/my-app' "$GITHUB_OUTPUT"
	grep -qx 'image_digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	grep -qx 'published_ref=ghcr.io/exampleorg/my-app:v1.2.3' "$GITHUB_OUTPUT"
	grep -qx 'published_digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	grep -qx 'published_tag=v1.2.3' "$GITHUB_OUTPUT"
	grep -qx 'publish_artifact=publish-results' "$GITHUB_OUTPUT"

	report="$PUBLISH_OUTPUT_DIR/publish.json"
	jq -e '.published == true' "$report" >/dev/null
	jq -e '.mode == "created"' "$report" >/dev/null
	jq -e '.published_digest == .image_digest' "$report" >/dev/null

	[[ "$(cat "$PUBLISH_OUTPUT_DIR/summary.md")" == *'### Immutable digest promotion'* ]]
	[[ "$(cat "$PUBLISH_OUTPUT_DIR/summary.md")" == *'no rebuild'* ]]
	! grep -Fq -- "secret-token" "$report"
	! grep -Fq -- "secret-token" "$PUBLISH_OUTPUT_DIR/summary.md"
}

@test "treats an existing tag at the same digest as idempotent" {
	export CRANE_EXISTING_DIGEST="$IMAGE_DIGEST"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 0 ]
	grep -qx 'publish_mode=unchanged' "$GITHUB_OUTPUT"
	grep -qx 'published=true' "$GITHUB_OUTPUT"
	[[ "$(cat "$PUBLISH_OUTPUT_DIR/summary.md")" == *'already pointed at the digest'* ]]
	! grep -Fq -- "copy " "$CRANE_ARGS_FILE"
}

@test "refuses to overwrite an existing tag at a different digest" {
	export CRANE_EXISTING_DIGEST="sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"already points to sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd; refusing to overwrite"* ]]
	! grep -Fq -- "copy " "$CRANE_ARGS_FILE"
	! grep -qx 'published=true' "$GITHUB_OUTPUT"
}

@test "rejects unprotected refs before authenticating" {
	export REF_PROTECTED="false"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"only allowed on protected tags"* ]]
	[ ! -s "$CRANE_ARGS_FILE" ]
}

@test "rejects branch refs" {
	export GITHUB_REF="refs/heads/main"
	export GITHUB_REF_NAME="main"
	export TARGET_TAG="main"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"requires a Git tag ref"* ]]
	[ ! -s "$CRANE_ARGS_FILE" ]
}

@test "rejects a target tag that is not the checked-out Git tag" {
	export TARGET_TAG="v9.9.9"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"TARGET_TAG must match the protected Git tag"* ]]
}

@test "rejects latest" {
	export TARGET_TAG="latest"
	export GITHUB_REF="refs/tags/latest"
	export GITHUB_REF_NAME="latest"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"not latest"* ]]
}

@test "rejects the sha-<short> tag convention" {
	export TARGET_TAG="sha-abcdef1"
	export GITHUB_REF="refs/tags/sha-abcdef1"
	export GITHUB_REF_NAME="sha-abcdef1"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must not reuse the sha-<short>"* ]]
}

@test "rejects an invalid OCI tag" {
	export TARGET_TAG="bad/tag"
	export GITHUB_REF="refs/tags/bad/tag"
	export GITHUB_REF_NAME="bad/tag"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must be a valid OCI tag"* ]]
}

@test "rejects missing image reference or digest" {
	export IMAGE_REF=""

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_REF and IMAGE_DIGEST are required together"* ]]
	[ ! -s "$CRANE_ARGS_FILE" ]
}

@test "rejects a non-sha256 digest" {
	export IMAGE_DIGEST="sha256:not-a-digest"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_DIGEST must be a sha256 digest"* ]]
}

@test "rejects images outside the repository owner" {
	export IMAGE_REF="ghcr.io/other-owner/my-app"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must be a lowercase GHCR image under ghcr.io/exampleorg"* ]]
}

@test "rejects missing registry credentials" {
	export GITHUB_TOKEN=""

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_TOKEN is required"* ]]
	[ ! -s "$CRANE_ARGS_FILE" ]
}

@test "rejects a missing actor" {
	export GITHUB_ACTOR=""

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_ACTOR is required"* ]]
}

@test "fails actionably when registry login fails" {
	export CRANE_LOGIN_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Registry login to ghcr.io failed"* ]]
}

@test "fails when promotion fails" {
	export CRANE_COPY_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Failed to promote"* ]]
	! grep -qx 'published=true' "$GITHUB_OUTPUT"
}

@test "fails when the promoted tag resolves to a different digest" {
	export CRANE_RESOLVED_DIGEST="sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"resolves to sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd, expected"* ]]
	! grep -qx 'published=true' "$GITHUB_OUTPUT"
}

@test "refuses to continue when the existing tag cannot be inspected" {
	export CRANE_INSPECT_ERROR="unauthorized: authentication failed"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Could not inspect the existing tag"* ]]
	! grep -Fq -- "copy " "$CRANE_ARGS_FILE"
}

@test "does not treat 404 in the tag name as a missing tag" {
	export TARGET_TAG="v404.0.0"
	export GITHUB_REF="refs/tags/v404.0.0"
	export GITHUB_REF_NAME="v404.0.0"
	export CRANE_INSPECT_ERROR="unauthorized: authentication failed for ghcr.io/exampleorg/my-app:v404.0.0"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Could not inspect the existing tag"* ]]
	! grep -Fq -- "copy " "$CRANE_ARGS_FILE"
}

@test "fails actionably when crane is unavailable" {
	export PATH="$(make_minimal_tool_path)"

	run bash "$REPO_ROOT/scripts/publish.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"crane is required"* ]]
}
