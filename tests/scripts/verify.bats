#!/usr/bin/env bats

load 'helpers'

setup() {
	cd "$BATS_TEST_TMPDIR"

	fake_bin="$(make_fake_verify_tools)"
	: >"$BATS_TEST_TMPDIR/cosign-args"
	: >"$BATS_TEST_TMPDIR/crane-args"
	: >"$BATS_TEST_TMPDIR/crane-stdin"
	: >"$BATS_TEST_TMPDIR/github-output"

	export PATH="$fake_bin:$PATH"
	export COSIGN_ARGS_FILE="$BATS_TEST_TMPDIR/cosign-args"
	export COSIGN_ATTESTATION_FILE="$BATS_TEST_TMPDIR/attestations.jsonl"
	export COSIGN_VERIFY_EXIT_CODE="0"
	export COSIGN_VERIFY_ATTESTATION_EXIT_CODE="0"
	export CRANE_ARGS_FILE="$BATS_TEST_TMPDIR/crane-args"
	export CRANE_STDIN_FILE="$BATS_TEST_TMPDIR/crane-stdin"
	export CRANE_LOGIN_EXIT_CODE="0"

	export IMAGE_REF="ghcr.io/exampleorg/my-app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	export GITHUB_REPOSITORY_OWNER="ExampleOrg"
	export GITHUB_REPOSITORY="exampleorg/repo"
	export GITHUB_REF="refs/heads/main"
	export GITHUB_EVENT_NAME="push"
	export GITHUB_SHA="$(printf 'c%.0s' {1..40})"
	export GITHUB_SERVER_URL="https://github.com"
	export CI_GATES_REPOSITORY="richardmoalic/ci-gates"
	export CI_GATES_SHA="$(printf 'b%.0s' {1..40})"
	export GITHUB_TOKEN="secret-token"
	export GITHUB_ACTOR="actor"
	export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
	export VERIFY_OUTPUT_DIR="$BATS_TEST_TMPDIR/verify-output"

	write_attestation_fixture
}

expected_builder() {
	printf 'https://github.com/richardmoalic/ci-gates/.github/workflows/attest.yml@%s' "$CI_GATES_SHA"
}

expected_identity_regexp() {
	printf '^https://github\.com/richardmoalic/ci-gates/\.github/workflows/attest\.yml@[^@]+$'
}

make_fake_verify_tools() {
	local dir="$BATS_TEST_TMPDIR/fake-bin"
	mkdir -p "$dir"

	cat >"$dir/cosign" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$COSIGN_ARGS_FILE"
printf 'cosign_repository=%s\n' "${COSIGN_REPOSITORY:-}" >>"$COSIGN_ARGS_FILE"
printf 'sigstore_id_token=%s\n' "${SIGSTORE_ID_TOKEN:-}" >>"$COSIGN_ARGS_FILE"
printf 'tuf_root=%s\n' "${TUF_ROOT:-}" >>"$COSIGN_ARGS_FILE"
printf 'github_token=%s\n' "${GITHUB_TOKEN:-}" >>"$COSIGN_ARGS_FILE"
printf 'github_actor=%s\n' "${GITHUB_ACTOR:-}" >>"$COSIGN_ARGS_FILE"

case "${1:-}" in
verify)
	printf '[]\n'
	exit "${COSIGN_VERIFY_EXIT_CODE:-0}"
	;;
verify-attestation)
	if [ -n "${COSIGN_ATTESTATION_FILE:-}" ] && [ -f "$COSIGN_ATTESTATION_FILE" ]; then
		cat "$COSIGN_ATTESTATION_FILE"
	fi
	exit "${COSIGN_VERIFY_ATTESTATION_EXIT_CODE:-0}"
	;;
*)
	echo "unexpected cosign command: ${1:-}" >&2
	exit 1
	;;
esac
SH
	chmod +x "$dir/cosign"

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
	printf '%s\n' "${CRANE_DIGEST_VALUE:-$IMAGE_DIGEST}"
	exit "${CRANE_DIGEST_EXIT_CODE:-0}"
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

write_attestation_fixture() {
	local subject_digest="${1:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
	local builder="${2:-$(expected_builder)}"
	local build_type="${3:-https://github.com/richardmoalic/ci-gates/build/v1}"
	local source_uri="${4:-git+https://github.com/exampleorg/repo@refs/heads/main}"
	local source_digest="${5:-$GITHUB_SHA}"
	local image="${6:-ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
	local predicate_type="${7:-https://slsa.dev/provenance/v0.2}"
	local statement

	statement="$(jq -nc \
		--arg subject_digest "$subject_digest" \
		--arg image "$image" \
		--arg builder "$builder" \
		--arg build_type "$build_type" \
		--arg source_uri "$source_uri" \
		--arg source_digest "$source_digest" \
		--arg predicate_type "$predicate_type" \
		'{
			_type: "https://in-toto.io/Statement/v0.1",
			subject: [{name: $image, digest: {sha256: $subject_digest}}],
			predicateType: $predicate_type,
			predicate: {
				builder: {id: $builder},
				buildType: $build_type,
				invocation: {
					configSource: {
						uri: $source_uri,
						digest: {sha1: $source_digest}
					},
					parameters: {image: $image}
				}
			}
		}')" || return 1

	jq -nc \
		--arg payload "$(printf '%s' "$statement" | base64 -w0)" \
		'{payloadType: "application/vnd.in-toto+json", payload: $payload, signatures: []}' \
		>"$COSIGN_ATTESTATION_FILE"
}

make_minimal_tool_path() {
	local include_tool="$1"
	local dir="$BATS_TEST_TMPDIR/minimal-path-$include_tool"
	local tool

	mkdir -p "$dir"
	for tool in bash base64 cat jq mkdir mktemp rm tr; do
		ln -s "$(command -v "$tool")" "$dir/$tool"
	done
	printf '%s' "$dir"
}

@test "verifies the signature and SLSA provenance" {
	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"verify: signature and SLSA provenance verified for ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"* ]]
	grep -Fq -- "verify --certificate-identity-regexp $(expected_identity_regexp) --certificate-github-workflow-repository exampleorg/repo --certificate-github-workflow-ref refs/heads/main --certificate-github-workflow-sha $GITHUB_SHA --certificate-github-workflow-trigger push --certificate-oidc-issuer https://token.actions.githubusercontent.com --timeout 5m ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$COSIGN_ARGS_FILE"
	grep -Fq -- "verify-attestation --type slsaprovenance --certificate-identity-regexp $(expected_identity_regexp) --certificate-github-workflow-repository exampleorg/repo --certificate-github-workflow-ref refs/heads/main --certificate-github-workflow-sha $GITHUB_SHA --certificate-github-workflow-trigger push --certificate-oidc-issuer https://token.actions.githubusercontent.com --timeout 5m ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$COSIGN_ARGS_FILE"
	grep -Fq -- "auth login ghcr.io --username actor --password-stdin" "$CRANE_ARGS_FILE"
	[ "$(cat "$CRANE_STDIN_FILE")" = "secret-token" ]
	! grep -Fq -- "secret-token" "$COSIGN_ARGS_FILE"
	grep -Fxq 'github_token=' "$COSIGN_ARGS_FILE"
	grep -Fxq 'github_actor=' "$COSIGN_ARGS_FILE"
}

@test "writes verification outputs, report, and summary" {
	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 0 ]
	grep -qx 'has_verification=true' "$GITHUB_OUTPUT"
	grep -qx 'image_ref=ghcr.io/exampleorg/my-app' "$GITHUB_OUTPUT"
	grep -qx 'image_digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	grep -qx 'verified_digest=ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$GITHUB_OUTPUT"
	grep -Fxq "certificate_identity=$(expected_identity_regexp)" "$GITHUB_OUTPUT"
	grep -qx 'oidc_issuer=https://token.actions.githubusercontent.com' "$GITHUB_OUTPUT"
	grep -qx 'source_ref=refs/heads/main' "$GITHUB_OUTPUT"
	grep -qx "source_digest=$GITHUB_SHA" "$GITHUB_OUTPUT"
	grep -qx 'verification_artifact=verify-results' "$GITHUB_OUTPUT"

	report="$VERIFY_OUTPUT_DIR/verification.json"
	jq -e '.verified == true' "$report" >/dev/null
	jq -e '.signature.verified == true' "$report" >/dev/null
	jq -e '.provenance.verified == true' "$report" >/dev/null
	jq -e --arg identity "$(expected_identity_regexp)" '.signature.certificate_identity == $identity' "$report" >/dev/null
	jq -e --arg sha "$GITHUB_SHA" '.provenance.source_digest == $sha' "$report" >/dev/null

	[[ "$(cat "$VERIFY_OUTPUT_DIR/summary.md")" == *'### In-run verification'* ]]
	[[ "$(cat "$VERIFY_OUTPUT_DIR/summary.md")" == *'smoke check only'* ]]
	! grep -Fq -- "secret-token" "$report"
	! grep -Fq -- "secret-token" "$VERIFY_OUTPUT_DIR/summary.md"
}

@test "scrubs cosign, sigstore, and crane configuration environment" {
	export COSIGN_REPOSITORY="https://evil.invalid/signatures"
	export SIGSTORE_ID_TOKEN="evil-token"
	export TUF_ROOT="/evil/tuf"
	export CRANE_CONFIG="/evil/crane"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 0 ]
	grep -Fxq 'cosign_repository=' "$COSIGN_ARGS_FILE"
	grep -Fxq 'sigstore_id_token=' "$COSIGN_ARGS_FILE"
	grep -Fxq 'tuf_root=' "$COSIGN_ARGS_FILE"
}

@test "rejects missing image reference or digest" {
	export IMAGE_REF=""

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_REF and IMAGE_DIGEST are required together"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects a tagged image reference" {
	export IMAGE_REF="ghcr.io/exampleorg/my-app:sha-abcdef1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must not contain a tag or digest"* ]]
}

@test "rejects a non-sha256 digest" {
	export IMAGE_DIGEST="sha256:not-a-digest"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_DIGEST must be a sha256 digest"* ]]
}

@test "rejects images outside the repository owner" {
	export IMAGE_REF="ghcr.io/other-owner/my-app"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must be a lowercase GHCR image under ghcr.io/exampleorg"* ]]
}

@test "rejects pull-request refs" {
	export GITHUB_REF="refs/pull/1/merge"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"requires a branch or tag ref"* ]]
}

@test "rejects missing platform identity metadata" {
	export CI_GATES_SHA=""

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"CI_GATES_SHA"* ]]
}

@test "rejects missing registry credentials" {
	export GITHUB_TOKEN=""

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_TOKEN is required"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects a missing actor" {
	export GITHUB_ACTOR=""

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_ACTOR is required"* ]]
}

@test "fails actionably when registry login fails" {
	export CRANE_LOGIN_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Registry login to ghcr.io failed"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "fails when signature verification fails" {
	export COSIGN_VERIFY_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cosign verify failed"* ]]
	! grep -qx 'has_verification=true' "$GITHUB_OUTPUT"
}

@test "fails when attestation verification fails" {
	export COSIGN_VERIFY_ATTESTATION_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cosign verify-attestation failed"* ]]
	! grep -qx 'has_verification=true' "$GITHUB_OUTPUT"
}

@test "rejects empty attestation output" {
	: >"$COSIGN_ATTESTATION_FILE"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"returned no attestations"* ]]
}

@test "rejects provenance for a different digest" {
	write_attestation_fixture "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "rejects provenance for a different source commit" {
	write_attestation_fixture "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"$(expected_builder)" \
		"https://github.com/richardmoalic/ci-gates/build/v1" \
		"git+https://github.com/exampleorg/repo@refs/heads/main" \
		"$(printf 'd%.0s' {1..40})"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "rejects provenance from a different builder" {
	write_attestation_fixture "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"https://github.com/evil/ci-gates/.github/workflows/attest.yml@$(printf 'e%.0s' {1..40})"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "rejects provenance with a different build type" {
	write_attestation_fixture "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"$(expected_builder)" \
		"https://github.com/richardmoalic/ci-gates/other-build/v1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "rejects provenance for a different source ref" {
	write_attestation_fixture "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"$(expected_builder)" \
		"https://github.com/richardmoalic/ci-gates/build/v1" \
		"git+https://github.com/exampleorg/repo@refs/heads/release"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "rejects provenance for a different image parameter" {
	write_attestation_fixture "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"$(expected_builder)" \
		"https://github.com/richardmoalic/ci-gates/build/v1" \
		"git+https://github.com/exampleorg/repo@refs/heads/main" \
		"$GITHUB_SHA" \
		"ghcr.io/exampleorg/other-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "rejects provenance with a different predicate type" {
	write_attestation_fixture "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"$(expected_builder)" \
		"https://github.com/richardmoalic/ci-gates/build/v1" \
		"git+https://github.com/exampleorg/repo@refs/heads/main" \
		"$GITHUB_SHA" \
		"ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"https://slsa.dev/provenance/v1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"No SLSA v0.2 provenance matched"* ]]
}

@test "accepts an array-form attestation output" {
	jq -s '.' "$COSIGN_ATTESTATION_FILE" >"$BATS_TEST_TMPDIR/attestations-array.json"
	mv "$BATS_TEST_TMPDIR/attestations-array.json" "$COSIGN_ATTESTATION_FILE"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 0 ]
	grep -qx 'has_verification=true' "$GITHUB_OUTPUT"
}

@test "rejects malformed attestation JSON" {
	printf 'not-json\n' >"$COSIGN_ATTESTATION_FILE"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"returned no valid attestation JSON"* ]]
}

@test "fails actionably when cosign is unavailable" {
	path_without_cosign="$(make_minimal_tool_path crane)"
	cp "$fake_bin/crane" "$path_without_cosign/crane"
	export PATH="$path_without_cosign"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cosign is required"* ]]
}

@test "fails actionably when crane is unavailable" {
	path_without_crane="$(make_minimal_tool_path cosign)"
	cp "$fake_bin/cosign" "$path_without_crane/cosign"
	export PATH="$path_without_crane"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"crane is required"* ]]
}

@test "consumer mode verifies explicit source, builder, and release tag" {
	export VERIFY_MODE="consumer"
	export VERIFY_SOURCE_REPOSITORY="exampleorg/repo"
	export VERIFY_SOURCE_REF="refs/tags/v1.2.3"
	export VERIFY_SOURCE_SHA="$(printf 'd%.0s' {1..40})"
	export VERIFY_SOURCE_EVENT="push"
	export VERIFY_BUILDER_SHA="$(printf 'e%.0s' {1..40})"
	export VERIFY_IMAGE_TAG="v1.2.3"
	export CRANE_DIGEST_VALUE="$IMAGE_DIGEST"

	write_attestation_fixture \
		"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"https://github.com/richardmoalic/ci-gates/.github/workflows/attest.yml@$VERIFY_BUILDER_SHA" \
		"https://github.com/richardmoalic/ci-gates/build/v1" \
		"git+https://github.com/exampleorg/repo@refs/tags/v1.2.3" \
		"$VERIFY_SOURCE_SHA"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- "digest ghcr.io/exampleorg/my-app:v1.2.3" "$CRANE_ARGS_FILE"
	grep -Fq -- "verify --certificate-identity-regexp $(expected_identity_regexp) --certificate-github-workflow-repository exampleorg/repo --certificate-github-workflow-ref refs/tags/v1.2.3 --certificate-github-workflow-sha $VERIFY_SOURCE_SHA --certificate-github-workflow-trigger push --certificate-oidc-issuer https://token.actions.githubusercontent.com --timeout 5m ghcr.io/exampleorg/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$COSIGN_ARGS_FILE"
	grep -qx 'has_verification=true' "$GITHUB_OUTPUT"
	grep -qx 'mode=consumer' "$GITHUB_OUTPUT"
	grep -qx 'image_tag=v1.2.3' "$GITHUB_OUTPUT"
	grep -qx "source_repository=exampleorg/repo" "$GITHUB_OUTPUT"
	grep -qx "source_ref=refs/tags/v1.2.3" "$GITHUB_OUTPUT"
	grep -qx "source_digest=$VERIFY_SOURCE_SHA" "$GITHUB_OUTPUT"
	grep -qx "source_event=push" "$GITHUB_OUTPUT"
	grep -qx "builder_sha=$VERIFY_BUILDER_SHA" "$GITHUB_OUTPUT"
	grep -qx 'verification_artifact=consumer-verify-results' "$GITHUB_OUTPUT"

	report="$VERIFY_OUTPUT_DIR/verification.json"
	jq -e '.mode == "consumer"' "$report" >/dev/null
	jq -e '.image_tag == "v1.2.3"' "$report" >/dev/null
	jq -e --arg repository "exampleorg/repo" '.provenance.source_repository == $repository' "$report" >/dev/null
	jq -e --arg sha "$VERIFY_BUILDER_SHA" '.provenance.builder_sha == $sha' "$report" >/dev/null
	jq -e '.source_event == "push"' "$report" >/dev/null
	[[ "$(cat "$VERIFY_OUTPUT_DIR/summary.md")" == *'### Independent consumer verification'* ]]
	[[ "$(cat "$VERIFY_OUTPUT_DIR/summary.md")" == *'independent verification against the consumer-pinned'* ]]
}

@test "consumer mode rejects a tag that resolves to a different digest" {
	export VERIFY_MODE="consumer"
	export VERIFY_IMAGE_TAG="v1.2.3"
	export CRANE_DIGEST_VALUE="sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"resolves to sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "consumer mode rejects an invalid release tag" {
	export VERIFY_MODE="consumer"
	export VERIFY_IMAGE_TAG="bad/tag"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VERIFY_IMAGE_TAG is not a valid OCI tag"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "consumer mode rejects the latest tag" {
	export VERIFY_MODE="consumer"
	export VERIFY_IMAGE_TAG="Latest"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VERIFY_IMAGE_TAG must not be latest"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "consumer mode rejects a sha-* build tag" {
	export VERIFY_MODE="consumer"
	export VERIFY_IMAGE_TAG="sha-abc1234"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VERIFY_IMAGE_TAG must not be a sha-* build tag"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects a malformed source event" {
	export VERIFY_SOURCE_EVENT="push;rm"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"must be a GitHub event name"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "consumer mode derives the image owner from the explicit source repository" {
	export IMAGE_REF="ghcr.io/otherowner/my-app"
	export VERIFY_MODE="consumer"
	export VERIFY_SOURCE_REPOSITORY="otherowner/repo"
	export VERIFY_SOURCE_REF="refs/tags/v1.2.3"
	export VERIFY_SOURCE_SHA="$(printf 'd%.0s' {1..40})"
	export VERIFY_SOURCE_EVENT="push"
	export VERIFY_BUILDER_SHA="$(printf 'e%.0s' {1..40})"

	write_attestation_fixture \
		"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" \
		"https://github.com/richardmoalic/ci-gates/.github/workflows/attest.yml@$VERIFY_BUILDER_SHA" \
		"https://github.com/richardmoalic/ci-gates/build/v1" \
		"git+https://github.com/otherowner/repo@refs/tags/v1.2.3" \
		"$VERIFY_SOURCE_SHA" \
		"ghcr.io/otherowner/my-app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 0 ]
	grep -qx 'image_ref=ghcr.io/otherowner/my-app' "$GITHUB_OUTPUT"
	grep -qx 'source_repository=otherowner/repo' "$GITHUB_OUTPUT"
	grep -Fq -- "verify --certificate-identity-regexp $(expected_identity_regexp) --certificate-github-workflow-repository otherowner/repo" "$COSIGN_ARGS_FILE"
}

@test "rejects an image outside the explicit source repository owner" {
	export VERIFY_MODE="consumer"
	export VERIFY_SOURCE_REPOSITORY="otherowner/repo"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"under ghcr.io/otherowner"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects an unsupported verification mode" {
	export VERIFY_MODE="other"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VERIFY_MODE must be in-run or consumer"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects an explicit builder SHA that is not a commit" {
	export VERIFY_BUILDER_SHA="not-a-sha"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"CI_GATES_SHA or VERIFY_BUILDER_SHA"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "rejects an explicit pull-request source ref" {
	export VERIFY_SOURCE_REF="refs/pull/1/merge"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"requires a branch or tag ref"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}

@test "fails actionably when a release tag cannot be resolved" {
	export VERIFY_MODE="consumer"
	export VERIFY_IMAGE_TAG="v1.2.3"
	export CRANE_DIGEST_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/verify.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Could not resolve ghcr.io/exampleorg/my-app:v1.2.3"* ]]
	[ ! -s "$COSIGN_ARGS_FILE" ]
}
