#!/usr/bin/env bats

load 'helpers'

setup() {
	WORK="$BATS_TEST_TMPDIR/repo"
	REMOTE="$BATS_TEST_TMPDIR/remote.git"
	FAKE_BIN="$BATS_TEST_TMPDIR/fake-bin"
	FAKE_GH_LOG="$BATS_TEST_TMPDIR/gh.log"
	FAKE_GH_NOTES="$BATS_TEST_TMPDIR/release-notes.md"
	ALLOWED_SIGNERS="$BATS_TEST_TMPDIR/allowed_signers"
	KEY_FILE="$BATS_TEST_TMPDIR/signing-key"

	mkdir -p "$WORK" "$FAKE_BIN"
	ssh-keygen -q -t ed25519 -N '' -f "$KEY_FILE"
	printf 'ci-gates-release %s\n' "$(ssh-keygen -y -f "$KEY_FILE")" >"$ALLOWED_SIGNERS"

	git init -q --bare "$REMOTE"
	git init -q -b main "$WORK"
	git -C "$WORK" config user.name "ci-gates"
	git -C "$WORK" config user.email "ci-gates@example.invalid"
	git -C "$WORK" remote add origin "$REMOTE"

	printf 'base\n' >"$WORK/file.txt"
	git -C "$WORK" add file.txt
	git -C "$WORK" commit -q -m "Initial commit"
	printf 'feature\n' >>"$WORK/file.txt"
	git -C "$WORK" commit -qam "feat: add release automation"
	printf 'fix\n' >>"$WORK/file.txt"
	git -C "$WORK" commit -qam "fix: correct tag handling"
	git -C "$WORK" push -q -u origin main

	cat >"$FAKE_BIN/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${GH_TOKEN:-}" != "test-token" ]]; then
	printf 'missing or unexpected GH_TOKEN\n' >&2
	exit 9
fi
printf '%s\n' "$*" >>"$FAKE_GH_LOG"

if [[ "${1:-}" == "release" && "${2:-}" == "create" ]]; then
	if [[ -n "${FAKE_GH_FAIL:-}" ]]; then
		printf 'simulated GitHub release failure\n' >&2
		exit 1
	fi
	args=("$@")
	for ((i = 0; i < ${#args[@]}; i++)); do
		if [[ "${args[$i]}" == "--notes-file" ]]; then
			cp "${args[$((i + 1))]}" "$FAKE_GH_NOTES"
		fi
	done
	printf 'https://github.com/example/ci-gates/releases/tag/%s\n' "${3:-}"
	exit 0
fi
printf 'unexpected gh invocation\n' >&2
exit 2
SH
	chmod +x "$FAKE_BIN/gh"

	export GH_BIN="$FAKE_BIN/gh"
	export FAKE_GH_LOG FAKE_GH_NOTES
	export RELEASE_VERSION="1.0.0"
	export RELEASE_REPOSITORY="richardmoalic/ci-gates"
	export RELEASE_COMMIT="$(git -C "$WORK" rev-parse HEAD)"
	export RELEASE_REF="refs/heads/main"
	export RELEASE_SIGNING_KEY="$(cat "$KEY_FILE")"
	export RELEASE_TOKEN="test-token"
	export RELEASE_OUTPUT_DIR="$BATS_TEST_TMPDIR/release-output"
	export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
	export GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/summary.md"
	: >"$GITHUB_OUTPUT"
	: >"$GITHUB_STEP_SUMMARY"

	cd "$WORK"
}

run_release() {
	run bash "$REPO_ROOT/scripts/release-platform.sh"
}

@test "creates signed semver and moving major tags with a Conventional Commit changelog" {
	run_release

	[ "$status" -eq 0 ]
	[[ "$output" == *"release-platform: released v1.0.0 at ${RELEASE_COMMIT}; v1 now points to ${RELEASE_COMMIT}"* ]]

	git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1.0.0
	git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1
	[ "$(git -C "$REMOTE" cat-file -t refs/tags/v1.0.0)" = "tag" ]
	[ "$(git -C "$REMOTE" cat-file -t refs/tags/v1)" = "tag" ]
	[ "$(git -C "$REMOTE" rev-parse 'refs/tags/v1.0.0^{commit}')" = "$RELEASE_COMMIT" ]
	[ "$(git -C "$REMOTE" rev-parse 'refs/tags/v1^{commit}')" = "$RELEASE_COMMIT" ]

	git -c gpg.format=ssh -c "gpg.ssh.allowedSignersFile=$ALLOWED_SIGNERS" tag -v v1.0.0 >/dev/null 2>&1
	git -c gpg.format=ssh -c "gpg.ssh.allowedSignersFile=$ALLOWED_SIGNERS" tag -v v1 >/dev/null 2>&1

	changelog="$RELEASE_OUTPUT_DIR/changelog.md"
	grep -Fq '## v1.0.0' "$changelog"
	grep -Fq '#### Features' "$changelog"
	grep -Fq 'add release automation' "$changelog"
	grep -Fq '#### Bug Fixes' "$changelog"
	grep -Fq 'correct tag handling' "$changelog"
	! grep -Fq 'Initial commit' "$changelog"
	cmp -s "$changelog" "$FAKE_GH_NOTES"

	grep -Fq 'release create v1.0.0 --repo richardmoalic/ci-gates --verify-tag --title v1.0.0 --notes-file' "$FAKE_GH_LOG"
	! grep -Fq 'test-token' "$FAKE_GH_LOG"

	jq -e --arg commit "$RELEASE_COMMIT" \
		'.version == "1.0.0" and .version_tag == "v1.0.0" and .major_tag == "v1" and .commit == $commit' \
		"$RELEASE_OUTPUT_DIR/release.json" >/dev/null
	grep -qx 'version=1.0.0' "$GITHUB_OUTPUT"
	grep -qx 'major_tag=v1' "$GITHUB_OUTPUT"
	grep -Fq 'Signed immutable tag: `v1.0.0`' "$GITHUB_STEP_SUMMARY"
	! grep -Fq 'PRIVATE KEY' "$RELEASE_OUTPUT_DIR/summary.md"
	! grep -Fq 'PRIVATE KEY' "$RELEASE_OUTPUT_DIR/release.json"
}

@test "moves the major tag forward on later releases while keeping old tags immutable" {
	run_release
	[ "$status" -eq 0 ]
	first_commit="$RELEASE_COMMIT"

	printf 'next\n' >>"$WORK/file.txt"
	git -C "$WORK" commit -qam "feat: add another release"
	git -C "$WORK" push -q origin main
	export RELEASE_VERSION="1.1.0"
	export RELEASE_COMMIT="$(git -C "$WORK" rev-parse HEAD)"
	export RELEASE_OUTPUT_DIR="$BATS_TEST_TMPDIR/release-output-1.1.0"

	run_release

	[ "$status" -eq 0 ]
	[ "$(git -C "$REMOTE" rev-parse 'refs/tags/v1^{commit}')" = "$RELEASE_COMMIT" ]
	[ "$(git -C "$REMOTE" rev-parse 'refs/tags/v1.0.0^{commit}')" = "$first_commit" ]
	[ "$(git -C "$REMOTE" rev-parse 'refs/tags/v1.1.0^{commit}')" = "$RELEASE_COMMIT" ]
	grep -Fq '## v1.1.0' "$RELEASE_OUTPUT_DIR/changelog.md"
	grep -Fq 'add another release' "$RELEASE_OUTPUT_DIR/changelog.md"
	! grep -Fq 'add release automation' "$RELEASE_OUTPUT_DIR/changelog.md"
}

@test "uses a lease when moving an existing major tag" {
	run_release
	[ "$status" -eq 0 ]

	printf 'next\n' >>"$WORK/file.txt"
	git -C "$WORK" commit -qam "feat: add leased release"
	git -C "$WORK" push -q origin main
	export RELEASE_VERSION="1.1.0"
	export RELEASE_COMMIT="$(git -C "$WORK" rev-parse HEAD)"
	export RELEASE_OUTPUT_DIR="$BATS_TEST_TMPDIR/release-output-lease"

	cat >"$FAKE_BIN/git" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$FAKE_GIT_LOG"
exec "$REAL_GIT" "$@"
SH
	chmod +x "$FAKE_BIN/git"
	export REAL_GIT="$(command -v git)"
	export GIT_BIN="$FAKE_BIN/git"
	export FAKE_GIT_LOG="$BATS_TEST_TMPDIR/git.log"

	run_release

	[ "$status" -eq 0 ]
	grep -Fq 'push --atomic --force-with-lease=refs/tags/v1:' "$FAKE_GIT_LOG"
	grep -Fq 'refs/tags/v1.1.0:refs/tags/v1.1.0' "$FAKE_GIT_LOG"
}

@test "refuses to overwrite an existing release tag" {
	run_release
	[ "$status" -eq 0 ]
	gh_lines="$(wc -l <"$FAKE_GH_LOG")"

	export RELEASE_OUTPUT_DIR="$BATS_TEST_TMPDIR/release-output-retry"
	run_release

	[ "$status" -eq 1 ]
	[[ "$output" == *"tag v1.0.0 already exists; release tags are immutable"* ]]
	[ "$(wc -l <"$FAKE_GH_LOG")" -eq "$gh_lines" ]
}

@test "refuses a version that is not newer than an existing release" {
	git -C "$WORK" tag v1.2.0
	git -C "$WORK" push -q origin refs/tags/v1.2.0

	run_release

	[ "$status" -eq 1 ]
	[[ "$output" == *"v1.0.0 is not newer than existing release v1.2.0"* ]]
	[ ! -s "$FAKE_GH_LOG" ]
	! git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1
}

@test "refuses to move a major tag backwards" {
	git -C "$WORK" checkout -q --detach
	git -C "$WORK" commit -q --allow-empty -m "feat: side branch commit"
	side_commit="$(git -C "$WORK" rev-parse HEAD)"
	git -C "$WORK" tag -a v1 -m "side v1" "$side_commit"
	git -C "$WORK" push -q origin refs/tags/v1
	git -C "$WORK" checkout -q main

	run_release

	[ "$status" -eq 1 ]
	[[ "$output" == *"refusing to move v1 backwards"* ]]
	[ ! -s "$FAKE_GH_LOG" ]
	[ "$(git -C "$REMOTE" rev-parse 'refs/tags/v1^{commit}')" = "$side_commit" ]
	! git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1.0.0
}

@test "rejects a non-Conventional commit in the release range" {
	printf 'bad\n' >>"$WORK/file.txt"
	git -C "$WORK" commit -qam "bad commit message"
	git -C "$WORK" push -q origin main
	export RELEASE_COMMIT="$(git -C "$WORK" rev-parse HEAD)"

	run_release

	[ "$status" -eq 1 ]
	[[ "$output" == *"is not a Conventional Commit"* ]]
	[ ! -s "$FAKE_GH_LOG" ]
	! git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1.0.0
}

@test "rejects an invalid signing key without pushing tags or creating a release" {
	export RELEASE_SIGNING_KEY="not a private key"

	run_release

	[ "$status" -eq 1 ]
	[[ "$output" == *"RELEASE_SIGNING_KEY is not a valid unencrypted SSH private key"* ]]
	[ ! -s "$FAKE_GH_LOG" ]
	! git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1.0.0
}

@test "fails actionably when GitHub release creation fails after tags are pushed" {
	export FAKE_GH_FAIL="true"

	run_release

	[ "$status" -eq 1 ]
	[[ "$output" == *"tags were pushed, but creating the GitHub release for v1.0.0 failed"* ]]
	git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1.0.0
	git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1
}

@test "fails actionably when cog is unavailable" {
	mkdir -p "$BATS_TEST_TMPDIR/minimal-bin"
	for tool in git ssh-keygen; do
		ln -s "$(command -v "$tool")" "$BATS_TEST_TMPDIR/minimal-bin/$tool"
	done
	ln -s "$FAKE_BIN/gh" "$BATS_TEST_TMPDIR/minimal-bin/gh"

	run env PATH="$BATS_TEST_TMPDIR/minimal-bin" /bin/bash "$REPO_ROOT/scripts/release-platform.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cog is required; run release-platform through mise"* ]]
	[ ! -s "$FAKE_GH_LOG" ]
}

@test "validates required inputs before touching the repository or GitHub" {
	unset RELEASE_SIGNING_KEY
	run_release
	[ "$status" -eq 1 ]
	[[ "$output" == *"PLATFORM_TAG_SIGNING_KEY is not configured"* ]]

	export RELEASE_SIGNING_KEY="$(cat "$KEY_FILE")"
	export RELEASE_VERSION="v1.0"
	run_release
	[ "$status" -eq 1 ]
	[[ "$output" == *"is not valid semver"* ]]

	export RELEASE_VERSION="1.0.0"
	export RELEASE_REF="refs/heads/feature"
	run_release
	[ "$status" -eq 1 ]
	[[ "$output" == *"must run from refs/heads/main"* ]]

	export RELEASE_REF="refs/heads/main"
	export RELEASE_COMMIT="0000000000000000000000000000000000000000"
	run_release
	[ "$status" -eq 1 ]
	[[ "$output" == *"does not match RELEASE_COMMIT"* ]]

	[ ! -s "$FAKE_GH_LOG" ]
	! git -C "$REMOTE" show-ref --verify --quiet refs/tags/v1.0.0
}
