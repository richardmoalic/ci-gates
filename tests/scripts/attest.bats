#!/usr/bin/env bats

load 'helpers'

setup() {
	setup_repo
	git -C "$REPO" commit --allow-empty -q -m "fixture"
	cd "$REPO"

	fake_bin="$(make_fake_attest_tools)"
	: >"$BATS_TEST_TMPDIR/cosign-args"
	: >"$BATS_TEST_TMPDIR/docker-args"
	: >"$BATS_TEST_TMPDIR/docker-stdin"
	: >"$BATS_TEST_TMPDIR/github-output"
	: >"$BATS_TEST_TMPDIR/step-summary"

	export PATH="$fake_bin:$PATH"
	export COSIGN_ARGS_FILE="$BATS_TEST_TMPDIR/cosign-args"
	export DOCKER_ARGS_FILE="$BATS_TEST_TMPDIR/docker-args"
	export DOCKER_STDIN_FILE="$BATS_TEST_TMPDIR/docker-stdin"
	export COSIGN_SIGN_EXIT_CODE="0"
	export COSIGN_ATTEST_EXIT_CODE="0"
	export DOCKER_LOGIN_EXIT_CODE="0"

	export IMAGE_REF="ghcr.io/exampleorg/my-app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	export REF_PROTECTED="true"
	export GITHUB_REPOSITORY_OWNER="ExampleOrg"
	export GITHUB_REPOSITORY="exampleorg/repo"
	export GITHUB_SHA="$(git -C "$REPO" rev-parse HEAD)"
	export GITHUB_REF="refs/heads/main"
	export GITHUB_WORKFLOW_REF="exampleorg/repo/.github/workflows/ci.yml@refs/heads/main"
	export GITHUB_RUN_ID="12345"
	export GITHUB_RUN_ATTEMPT="1"
	export GITHUB_EVENT_NAME="push"
	export GITHUB_SERVER_URL="https://github.com"
	export CI_GATES_REPOSITORY="richardmoalic/ci-gates"
	export CI_GATES_SHA="$(printf 'b%.0s' {1..40})"
	export RUNNER_OS="Linux"
	export RUNNER_ARCH="X64"
	export GITHUB_TOKEN="secret-token"
	export GITHUB_ACTOR="actor"
	export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
	export GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/step-summary"
	export ATTEST_OUTPUT_DIR="$BATS_TEST_TMPDIR/attest-output"
}

make_fake_attest_tools() {
	local dir="$BATS_TEST_TMPDIR/fake-bin"
	mkdir -p "$dir"

	cat >"$dir/cosign" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%q ' "$@" >>"$COSIGN_ARGS_FILE"
printf '\n' >>"$COSIGN_ARGS_FILE"
printf 'cosign_repository=%s\n' "${COSIGN_REPOSITORY:-}" >>"$COSIGN_ARGS_FILE"
printf 'sigstore_id_token=%s\n' "${SIGSTORE_ID_TOKEN:-}" >>"$COSIGN_ARGS_FILE"
printf 'tuf_root=%s\n' "${TUF_ROOT:-}" >>"$COSIGN_ARGS_FILE"
printf 'github_token=%s\n' "${GITHUB_TOKEN:-}" >>"$COSIGN_ARGS_FILE"
printf 'github_actor=%s\n' "${GITHUB_ACTOR:-}" >>"$COSIGN_ARGS_FILE"

case "${1:-}" in
sign)
	exit "${COSIGN_SIGN_EXIT_CODE:-0}"
	;;
attest)
	exit "${COSIGN_ATTEST_EXIT_CODE:-0}"
	;;
*)
	echo "unexpected cosign command: ${1:-}" >&2
	exit 1
	;;
esac
SH
	chmod +x "$dir/cosign"

	cat >"$dir/docker" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%q ' "$@" >>"$DOCKER_ARGS_FILE"
printf '\n' >>"$DOCKER_ARGS_FILE"

case "${1:-}" in
login)
	cat >"$DOCKER_STDIN_FILE"
	exit "${DOCKER_LOGIN_EXIT_CODE:-0}"
	;;
*)
	echo "unexpected docker command: ${1:-}" >&2
	exit 1
	;;
esac
SH
	chmod +x "$dir/docker"

	printf '%s' "$dir"
}

make_minimal_tool_path() {
	local include_tool="$1"
	local dir="$BATS_TEST_TMPDIR/minimal-path-$include_tool"
	local tool

	mkdir -p "$dir"
	for tool in bash cat date git jq mkdir mktemp rm tr; do
		ln -s "$(command -v "$tool")" "$dir/$tool"
	done
	printf '%s' "$dir"
}

@test "signs the digest and attaches SLSA provenance" {
	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"attest: signed ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa and attached SLSA provenance"* ]]
	grep -Fq -- "sign --yes --oidc-provider github-actions --timeout 5m ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$COSIGN_ARGS_FILE"
	grep -Fq -- "attest --yes --oidc-provider github-actions --timeout 5m --predicate $ATTEST_OUTPUT_DIR/provenance.json --type slsaprovenance ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$COSIGN_ARGS_FILE"
	grep -Fq -- "login ghcr.io --username actor --password-stdin" "$DOCKER_ARGS_FILE"
	[ "$(cat "$DOCKER_STDIN_FILE")" = "secret-token" ]
	! grep -Fq -- "secret-token" "$COSIGN_ARGS_FILE"
	grep -Fxq 'github_token=' "$COSIGN_ARGS_FILE"
	grep -Fxq 'github_actor=' "$COSIGN_ARGS_FILE"
}

@test "writes attestation outputs and the job summary" {
	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 0 ]
	grep -qx 'has_attestation=true' "$GITHUB_OUTPUT"
	grep -qx 'image_ref=ghcr.io/exampleorg/my-app' "$GITHUB_OUTPUT"
	grep -qx 'image_digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	grep -qx 'signed_digest=ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	grep -qx "builder_id=https://github.com/richardmoalic/ci-gates/.github/workflows/attest.yml@$(printf 'b%.0s' {1..40})" "$GITHUB_OUTPUT"
	grep -qx "builder_sha=$(printf 'b%.0s' {1..40})" "$GITHUB_OUTPUT"
	grep -qx 'provenance_file=provenance.json' "$GITHUB_OUTPUT"
	grep -qx 'source_ref=refs/heads/main' "$GITHUB_OUTPUT"
	grep -qx "source_digest=$GITHUB_SHA" "$GITHUB_OUTPUT"
	grep -qx 'attestation_artifact=attest-results' "$GITHUB_OUTPUT"
	[[ "$(cat "$ATTEST_OUTPUT_DIR/summary.md")" == *'### Attestation'* ]]
	[[ "$(cat "$ATTEST_OUTPUT_DIR/summary.md")" == *'SLSA v0.2'* ]]
	[[ "$(cat "$ATTEST_OUTPUT_DIR/summary.md")" == *"$IMAGE_DIGEST"* ]]
}

@test "generates a provenance predicate with explicit completeness gaps" {
	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 0 ]
	provenance="$ATTEST_OUTPUT_DIR/provenance.json"
	jq -e '.builder.id == "https://github.com/richardmoalic/ci-gates/.github/workflows/attest.yml@bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"' "$provenance" >/dev/null
	jq -e '.buildType == "https://github.com/richardmoalic/ci-gates/build/v1"' "$provenance" >/dev/null
	jq -e '.invocation.configSource.uri == "git+https://github.com/exampleorg/repo@refs/heads/main"' "$provenance" >/dev/null
	jq -e --arg sha "$GITHUB_SHA" '.invocation.configSource.digest.sha1 == $sha' "$provenance" >/dev/null
	jq -e --arg ref "$GITHUB_REF" '.invocation.parameters.ref == $ref' "$provenance" >/dev/null
	jq -e '.materials | length == 2' "$provenance" >/dev/null
	jq -e '.metadata.completeness.parameters == false' "$provenance" >/dev/null
	jq -e '.metadata.completeness.materials == false' "$provenance" >/dev/null
	! grep -Fq -- "secret-token" "$provenance"
	! grep -Fq -- "secret-token" "$ATTEST_OUTPUT_DIR/summary.md"
}

@test "scrubs cosign and sigstore configuration environment" {
	export COSIGN_REPOSITORY="https://evil.invalid/signatures"
	export SIGSTORE_ID_TOKEN="evil-token"
	export TUF_ROOT="/evil/tuf"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 0 ]
	grep -Fxq 'cosign_repository=' "$COSIGN_ARGS_FILE"
	grep -Fxq 'sigstore_id_token=' "$COSIGN_ARGS_FILE"
	grep -Fxq 'tuf_root=' "$COSIGN_ARGS_FILE"
}

@test "rejects unprotected refs before authenticating or signing" {
	export REF_PROTECTED="false"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"only allowed on protected branches and tags"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
	[ ! -s "$DOCKER_ARGS_FILE" ]
}

@test "rejects missing registry credentials" {
	export GITHUB_TOKEN=""

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_TOKEN is required"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects a missing actor" {
	export GITHUB_ACTOR=""

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_ACTOR is required"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "fails actionably when docker login fails" {
	export DOCKER_LOGIN_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Docker login to ghcr.io failed"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "fails when signing fails" {
	export COSIGN_SIGN_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cosign sign failed"* ]]
	! grep -qx 'has_attestation=true' "$GITHUB_OUTPUT"
}

@test "fails when provenance attestation fails" {
	export COSIGN_ATTEST_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"provenance was not attached"* ]]
	! grep -qx 'has_attestation=true' "$GITHUB_OUTPUT"
}

@test "rejects missing image reference or digest" {
	export IMAGE_REF=""

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_REF and IMAGE_DIGEST are required together"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects a tagged image reference" {
	export IMAGE_REF="ghcr.io/exampleorg/my-app:sha-abcdef1"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must not contain a tag or digest"* ]]
}

@test "rejects a non-sha256 digest" {
	export IMAGE_DIGEST="sha256:not-a-digest"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_DIGEST must be a sha256 digest"* ]]
}

@test "rejects images outside the repository owner" {
	export IMAGE_REF="ghcr.io/other-owner/my-app"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must be a lowercase GHCR image under ghcr.io/exampleorg"* ]]
}

@test "rejects a checkout that does not match GITHUB_SHA" {
	export GITHUB_SHA="$(printf 'c%.0s' {1..40})"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"does not match GITHUB_SHA"* ]]
}

@test "rejects pull-request refs" {
	export GITHUB_REF="refs/pull/1/merge"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"requires a branch or tag ref"* ]]
}

@test "rejects missing platform provenance metadata" {
	export CI_GATES_REPOSITORY=""

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"CI_GATES_REPOSITORY"* ]]
}

@test "accepts a protected tag ref" {
	export GITHUB_REF="refs/tags/v1.2.3"
	export GITHUB_WORKFLOW_REF="exampleorg/repo/.github/workflows/ci.yml@refs/tags/v1.2.3"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 0 ]
	jq -e '.invocation.configSource.uri == "git+https://github.com/exampleorg/repo@refs/tags/v1.2.3"' "$ATTEST_OUTPUT_DIR/provenance.json" >/dev/null
}

@test "fails actionably when cosign is unavailable" {
	path_without_cosign="$(make_minimal_tool_path docker)"
	cp "$fake_bin/docker" "$path_without_cosign/docker"
	export PATH="$path_without_cosign"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cosign is required"* ]]
}

@test "fails actionably when docker is unavailable" {
	path_without_docker="$(make_minimal_tool_path cosign)"
	cp "$fake_bin/cosign" "$path_without_docker/cosign"
	export PATH="$path_without_docker"

	run bash "$REPO_ROOT/scripts/attest.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Docker is required"* ]]
}
