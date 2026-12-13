#!/usr/bin/env bash

# Used by the bats files after `load 'helpers'`.
# shellcheck disable=SC2034
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

setup_repo() {
	REPO="$BATS_TEST_TMPDIR/repo"
	mkdir -p "$REPO"
	git -C "$REPO" init -q
	git -C "$REPO" config user.email "ci-gates@example.invalid"
	git -C "$REPO" config user.name "ci-gates"
}

write_file() {
	local path="$1"
	mkdir -p "$(dirname "$path")"
	cat >"$path"
}

add_all() {
	git -C "$REPO" add .
}

commit_all() {
	git -C "$REPO" add .
	git -C "$REPO" commit -q -m "fixture"
}

make_fake_mise() {
	local subcommand="$1"
	local payload="$2"

	mkdir -p "$REPO/bin"
	printf '%s\n' "$payload" >"$REPO/bin/${subcommand}.json"
	cat >"$REPO/bin/mise" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    tasks)
        cat "$(dirname "$0")/tasks.json"
        ;;
    ls)
        cat "$(dirname "$0")/ls.json"
        ;;
    *)
        echo "unexpected mise args: $*" >&2
        exit 1
        ;;
esac
SH
	chmod +x "$REPO/bin/mise"
}
