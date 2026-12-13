#!/usr/bin/env bash
set -euo pipefail

root="${1:-.}"

if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	printf '::error::Not a git work tree: %s\n' "$root" >&2
	exit 1
fi
root="$(git -C "$root" rev-parse --show-toplevel)"

violations=0

report() {
	local file="$1" line="$2" message="$3"
	file="${file#"$root"/}"
	printf '::error file=%s,line=%s::%s\n' "$file" "$line" "$message" >&2
	violations=$((violations + 1))
}

policy_files=()

while IFS= read -r -d '' path; do
	case "$path" in
	.github/workflows/*.yml | .github/workflows/*.yaml)
		policy_files+=("$root/$path")
		;;
	.github/actions/*)
		case "$path" in
		*/action.yml | */action.yaml) policy_files+=("$root/$path") ;;
		esac
		;;
	scripts/*)
		case "$path" in
		scripts/remote-exec-lint.sh) ;;
		*) policy_files+=("$root/$path") ;;
		esac
		;;
	esac
done < <(git -C "$root" ls-files -z -- .github/workflows .github/actions scripts)

for path in "${policy_files[@]}"; do
	while IFS= read -r match; do
		report "$path" "${match%%:*}" "Unverified remote execution is not allowed: ${match#*:}"
	done < <(grep -nE '(curl|wget)[^#]*\|[[:space:]]*(sudo[[:space:]]+)?(bash|dash|ksh|sh)([[:space:]]|$|;)' "$path" || true)

	while IFS= read -r match; do
		report "$path" "${match%%:*}" "Unverified remote execution is not allowed: ${match#*:}"
	done < <(grep -nE '(bash|dash|ksh|sh)[[:space:]]+<\([[:space:]]*(curl|wget)' "$path" || true)

	while IFS= read -r match; do
		report "$path" "${match%%:*}" "Unverified remote execution is not allowed: ${match#*:}"
	done < <(grep -nE 'eval[[:space:]]+["'\'']?\$\((curl|wget)' "$path" || true)
done

if ((violations > 0)); then
	exit 1
fi

printf 'remote-exec-lint: OK\n'
