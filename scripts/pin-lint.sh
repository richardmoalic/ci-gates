#!/usr/bin/env bash
set -euo pipefail

root="${1:-.}"

if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
	printf '::error::Not a git work tree: %s\n' "$root" >&2
	exit 1
fi
root="$(git -C "$root" rev-parse --show-toplevel)"

if ! command -v yq >/dev/null 2>&1; then
	printf '::error::yq is required; run this gate through mise\n' >&2
	exit 1
fi

violations=0

report() {
	local file="$1" line="$2" message="$3"
	file="${file#"$root"/}"
	printf '::error file=%s,line=%s::%s\n' "$file" "$line" "$message" >&2
	violations=$((violations + 1))
}

report_file() {
	local file="$1" message="$2"
	file="${file#"$root"/}"
	printf '::error file=%s::%s\n' "$file" "$message" >&2
	violations=$((violations + 1))
}

trim_value() {
	local value="$1"
	value="${value%%#*}"
	value="${value#"${value%%[![:space:]]*}"}"
	value="${value%"${value##*[![:space:]]}"}"
	value="${value#\"}"
	value="${value%\"}"
	value="${value#\'}"
	value="${value%\'}"
	printf '%s' "$value"
}

is_full_sha() {
	[[ "$1" =~ ^[0-9a-fA-F]{40}$ || "$1" =~ ^[0-9a-fA-F]{64}$ ]]
}

is_semver() {
	[[ "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]]
}

is_major_tag() {
	[[ "$1" =~ ^v[0-9]+$ ]]
}

# report writes to stderr, not to the file being read.
# shellcheck disable=SC2094
check_uses() {
	local file="$1"
	local line line_no=0 raw spec ref

	while IFS= read -r line; do
		line_no=$((line_no + 1))
		[[ "$line" =~ ^[[:space:]]*-?[[:space:]]*uses:[[:space:]]*(.*)$ ]] || continue

		raw="$(trim_value "${BASH_REMATCH[1]}")"
		[[ -n "$raw" ]] || continue

		if [[ "$raw" == ./* || "$raw" == \$/* ]]; then
			continue
		fi

		if [[ "$raw" == docker://* ]]; then
			if [[ ! "$raw" =~ @sha256:[0-9a-fA-F]{64}$ ]]; then
				report "$file" "$line_no" "Docker action '$raw' must be digest-pinned (@sha256:...)."
			fi
			continue
		fi

		if [[ "$raw" != *@* ]]; then
			report "$file" "$line_no" "Reference '$raw' must include an @ref."
			continue
		fi

		spec="${raw%@*}"
		ref="${raw##*@}"

		if [[ "$spec" == */.github/workflows/* ]]; then
			if is_full_sha "$ref" || is_semver "$ref" || is_major_tag "$ref"; then
				continue
			fi
			report "$file" "$line_no" "Reusable workflow '$raw' must use a full SHA or protected semver tag."
		else
			if is_full_sha "$ref"; then
				continue
			fi
			report "$file" "$line_no" "Action '$raw' must be pinned to a full commit SHA."
		fi
	done <"$file"
}

check_images() {
	local file="$1"
	local image

	while IFS= read -r image; do
		[[ -n "$image" ]] || continue
		[[ "$image" == *"\${{"* ]] && continue
		if [[ ! "$image" =~ @sha256:[0-9a-fA-F]{64}$ ]]; then
			report_file "$file" "Container image '$image' must be digest-pinned (@sha256:...)."
		fi
	done < <(yq e -r '(.jobs // {}) | .[] | .container.image // ""' "$file" 2>/dev/null)

	while IFS= read -r image; do
		[[ -n "$image" ]] || continue
		[[ "$image" == *"\${{"* ]] && continue
		if [[ ! "$image" =~ @sha256:[0-9a-fA-F]{64}$ ]]; then
			report_file "$file" "Service image '$image' must be digest-pinned (@sha256:...)."
		fi
	done < <(yq e -r '(.jobs // {}) | .[] | (.services // {}) | .[] | .image // ""' "$file" 2>/dev/null)
}

workflow_files=()
policy_files=()

while IFS= read -r -d '' path; do
	case "$path" in
	.github/workflows/*.yml | .github/workflows/*.yaml)
		workflow_files+=("$root/$path")
		policy_files+=("$root/$path")
		;;
	.github/actions/*)
		case "$path" in
		*/action.yml | */action.yaml)
			workflow_files+=("$root/$path")
			policy_files+=("$root/$path")
			;;
		esac
		;;
	scripts/*)
		case "$path" in
		scripts/pin-lint.sh | scripts/remote-exec-lint.sh) ;;
		*) policy_files+=("$root/$path") ;;
		esac
		;;
	esac
done < <(git -C "$root" ls-files -z -- .github/workflows .github/actions scripts)

for path in "${workflow_files[@]}"; do
	check_uses "$path"
	check_images "$path"
done

for path in "${policy_files[@]}"; do
	while IFS= read -r match; do
		report "$path" "${match%%:*}" "Floating ':latest' reference is not allowed: ${match#*:}"
	done < <(grep -nE ':latest([^[:alnum:]_-]|$)' "$path" || true)

	while IFS= read -r match; do
		report "$path" "${match%%:*}" "Use a pinned release instead of releases/latest: ${match#*:}"
	done < <(grep -nE 'releases/latest' "$path" || true)
done

if ((violations > 0)); then
	exit 1
fi

printf 'pin-lint: OK\n'
