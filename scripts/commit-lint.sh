#!/usr/bin/env bash
set -euo pipefail

root="${1:-.}"
cog_bin="${COG_BIN:-cog}"
base_ref="${BASE_SHA:-}"
head_ref="${HEAD_SHA:-HEAD}"

if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	printf '::error::Not a git work tree: %s\n' "$root" >&2
	exit 1
fi
root="$(git -C "$root" rev-parse --show-toplevel)"

if ! command -v "$cog_bin" >/dev/null 2>&1; then
	printf '::error::cocogitto (%s) is required; run this gate through mise\n' "$cog_bin" >&2
	exit 1
fi

if [[ -z "$base_ref" || "$base_ref" =~ ^0+$ ]]; then
	if ! commits="$(git -C "$root" rev-list --max-count=1 "$head_ref")"; then
		printf '::error::Could not resolve commit %s.\n' "$head_ref" >&2
		exit 1
	fi
else
	if ! commits="$(git -C "$root" rev-list "${base_ref}..${head_ref}")"; then
		printf '::error::Could not resolve commit range %s..%s.\n' "$base_ref" "$head_ref" >&2
		exit 1
	fi
fi

if [[ -z "$commits" ]]; then
	printf 'commit-lint: OK (no commits)\n'
	exit 0
fi

tmp="$(mktemp "${TMPDIR:-/tmp}/commit-message.XXXXXX")"
cog_home="$(mktemp -d "${TMPDIR:-/tmp}/commit-lint-home.XXXXXX")"
trap 'rm -f "$tmp"; rm -rf "$cog_home"' EXIT

# cocogitto 7.0.0 panics when user.name is absent from git config. Give it an
# isolated home so the gate does not depend on the runner's git identity.
cat >"$cog_home/.gitconfig" <<'EOF'
[user]
	name = ci-gates
	email = ci-gates@users.noreply.github.com
EOF

failed=0
count=0
while IFS= read -r sha; do
	[[ -n "$sha" ]] || continue
	count=$((count + 1))
	git -C "$root" log -1 --format=%B "$sha" >"$tmp"

	if ! verify_output="$(HOME="$cog_home" "$cog_bin" verify --file "$tmp" 2>&1)"; then
		printf '%s\n' "$verify_output" >&2
		printf '::error::Commit %s does not follow Conventional Commits.\n' "$sha" >&2
		failed=1
	fi
done <<<"$commits"

if ((failed > 0)); then
	exit 1
fi

printf 'commit-lint: OK (%s commit(s))\n' "$count"
