#!/usr/bin/env bats

load 'helpers'

setup() {
	setup_repo
}

make_secret_file() {
	local path="$1"

	{
		printf '%s%s%s\n' '-----BEGIN' ' RSA PRIVATE KEY-----' ''
		head -c 1200 /dev/urandom | base64 | fold -w 64
		printf '%s%s%s\n' '-----END' ' RSA PRIVATE KEY-----' ''
	} >"$path"
}

make_fake_gitleaks() {
	local dir="$BATS_TEST_TMPDIR/fake-bin"
	mkdir -p "$dir"
	cat >"$dir/gitleaks" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$@" >"$GITLEAKS_ARGS_FILE"
exit "${GITLEAKS_EXIT_CODE:-0}"
SH
	chmod +x "$dir/gitleaks"
	printf '%s' "$dir"
}

@test "passes on a clean repository" {
	command -v gitleaks >/dev/null || skip "gitleaks is not installed"
	write_file "$REPO/README.md" <<'EOF'
clean
EOF
	commit_all

	run bash "$REPO_ROOT/scripts/secret-scan.sh" "$REPO"

	[ "$status" -eq 0 ]
	[[ "$output" == *"no leaks found"* ]]
}

@test "fails on a staged secret" {
	command -v gitleaks >/dev/null || skip "gitleaks is not installed"
	write_file "$REPO/README.md" <<'EOF'
clean
EOF
	commit_all
	make_secret_file "$REPO/leak.pem"
	git -C "$REPO" add leak.pem

	run bash "$REPO_ROOT/scripts/secret-scan.sh" --staged "$REPO"

	[ "$status" -eq 1 ]
	[[ "$output" == *"private-key"* ]]
}

@test "fails on a secret committed to history" {
	command -v gitleaks >/dev/null || skip "gitleaks is not installed"
	write_file "$REPO/README.md" <<'EOF'
clean
EOF
	commit_all
	make_secret_file "$REPO/leak.pem"
	commit_all

	run bash "$REPO_ROOT/scripts/secret-scan.sh" "$REPO"

	[ "$status" -eq 1 ]
	[[ "$output" == *"private-key"* ]]
}

@test "passes canonical flags and arguments to gitleaks" {
	fake_bin="$(make_fake_gitleaks)"
	args_file="$BATS_TEST_TMPDIR/gitleaks-args"

	run env PATH="$fake_bin:$PATH" GITLEAKS_ARGS_FILE="$args_file" \
		bash "$REPO_ROOT/scripts/secret-scan.sh" --staged

	[ "$status" -eq 0 ]
	mapfile -t args <"$args_file"
	[ "${args[0]}" = "git" ]
	[ "${args[1]}" = "--redact" ]
	[ "${args[2]}" = "--no-banner" ]
	[ "${args[3]}" = "--verbose" ]
	[ "${args[4]}" = "--exit-code" ]
	[ "${args[5]}" = "1" ]
	[ "${args[6]}" = "--staged" ]
}

@test "scopes full-history scans to HEAD by default" {
	fake_bin="$(make_fake_gitleaks)"
	args_file="$BATS_TEST_TMPDIR/gitleaks-args"

	run env PATH="$fake_bin:$PATH" GITLEAKS_ARGS_FILE="$args_file" \
		bash "$REPO_ROOT/scripts/secret-scan.sh"

	[ "$status" -eq 0 ]
	mapfile -t args <"$args_file"
	[ "${args[6]}" = "--log-opts=HEAD" ]
}

@test "does not override an explicit commit range" {
	fake_bin="$(make_fake_gitleaks)"
	args_file="$BATS_TEST_TMPDIR/gitleaks-args"

	run env PATH="$fake_bin:$PATH" GITLEAKS_ARGS_FILE="$args_file" \
		bash "$REPO_ROOT/scripts/secret-scan.sh" --log-opts=abc..def

	[ "$status" -eq 0 ]
	mapfile -t args <"$args_file"
	[ "${args[6]}" = "--log-opts=abc..def" ]
	[ "${#args[@]}" -eq 7 ]
}

@test "propagates the gitleaks exit code" {
	fake_bin="$(make_fake_gitleaks)"
	args_file="$BATS_TEST_TMPDIR/gitleaks-args"

	run env PATH="$fake_bin:$PATH" GITLEAKS_ARGS_FILE="$args_file" \
		GITLEAKS_EXIT_CODE=7 bash "$REPO_ROOT/scripts/secret-scan.sh"

	[ "$status" -eq 7 ]
}

@test "fails with an actionable error when gitleaks is missing" {
	empty_bin="$BATS_TEST_TMPDIR/empty-bin"
	mkdir -p "$empty_bin"

	run env PATH="$empty_bin" /bin/bash "$REPO_ROOT/scripts/secret-scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"gitleaks is required"* ]]
}
