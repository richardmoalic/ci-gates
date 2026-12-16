#!/usr/bin/env bats

load 'helpers'

setup() {
	setup_repo
}

commit_with() {
	local message="$1"
	git -C "$REPO" add .
	git -C "$REPO" commit -q -m "$message"
}

@test "accepts a valid commit message at HEAD" {
	write_file "$REPO/README.md" <<'EOF'
hello
EOF
	commit_with "feat: initial"

	run bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 0 ]
	[[ "$output" == *"commit-lint: OK (1 commit(s))"* ]]
}

@test "accepts a valid message without a global git identity" {
	write_file "$REPO/README.md" <<'EOF'
hello
EOF
	commit_with "feat: initial"

	empty_home="$BATS_TEST_TMPDIR/empty-home"
	mkdir -p "$empty_home"

	run env HOME="$empty_home" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
		bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 0 ]
	[[ "$output" == *"commit-lint: OK (1 commit(s))"* ]]
}

@test "rejects an invalid commit message at HEAD" {
	write_file "$REPO/README.md" <<'EOF'
hello
EOF
	commit_with "not a conventional commit"

	run bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 1 ]
	[[ "$output" == *"does not follow Conventional Commits"* ]]
}

@test "validates the commit range when a base SHA is provided" {
	write_file "$REPO/first.txt" <<'EOF'
first
EOF
	commit_with "feat: first"
	first="$(git -C "$REPO" rev-parse HEAD)"

	write_file "$REPO/second.txt" <<'EOF'
second
EOF
	commit_with "not conventional"

	run env BASE_SHA="$first" bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 1 ]
	[[ "$output" == *"does not follow Conventional Commits"* ]]
}

@test "validates base..HEAD_SHA without linting a synthetic merge commit at HEAD" {
	base_branch="$(git -C "$REPO" symbolic-ref --short HEAD)"
	write_file "$REPO/base.txt" <<'EOF'
base
EOF
	commit_with "feat: base"
	base="$(git -C "$REPO" rev-parse HEAD)"

	git -C "$REPO" checkout -q -b feature
	write_file "$REPO/feature.txt" <<'EOF'
feature
EOF
	commit_with "feat: feature"
	head="$(git -C "$REPO" rev-parse HEAD)"

	git -C "$REPO" checkout -q "$base_branch"
	git -C "$REPO" merge -q --no-ff feature -m "Merge feature"

	run env BASE_SHA="$base" HEAD_SHA="$head" \
		bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 0 ]
	[[ "$output" == *"commit-lint: OK (1 commit(s))"* ]]
}

@test "treats an all-zero base as a request to validate HEAD" {
	write_file "$REPO/README.md" <<'EOF'
hello
EOF
	commit_with "feat: initial"

	run env BASE_SHA="0000000000000000000000000000000000000000" \
		bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 0 ]
	[[ "$output" == *"commit-lint: OK (1 commit(s))"* ]]
}

@test "fails with an actionable error when cocogitto is unavailable" {
	write_file "$REPO/README.md" <<'EOF'
hello
EOF
	commit_with "feat: initial"

	run env COG_BIN="$BATS_TEST_TMPDIR/missing-cog" \
		bash "$REPO_ROOT/scripts/commit-lint.sh" "$REPO"

	[ "$status" -eq 1 ]
	[[ "$output" == *"cocogitto"* ]]
	[[ "$output" == *"run this gate through mise"* ]]
}

@test "rejects a path that is not a git work tree" {
	mkdir -p "$BATS_TEST_TMPDIR/not-a-repo"

	run bash "$REPO_ROOT/scripts/commit-lint.sh" "$BATS_TEST_TMPDIR/not-a-repo"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Not a git work tree"* ]]
}
