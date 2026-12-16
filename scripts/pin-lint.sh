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

# report writes to stderr, not to the file being read.
# shellcheck disable=SC2094
check_dockerfile() {
	local file="$1"
	local line line_no=0 rest token image image_lc alias
	local -a tokens=()
	local -a stage_aliases=()
	local idx seen_alias is_stage

	while IFS= read -r line || [[ -n "$line" ]]; do
		line_no=$((line_no + 1))
		line="${line%$'\r'}"
		[[ "$line" =~ ^[[:space:]]*# ]] && continue
		[[ "$line" =~ ^[[:space:]]*[Ff][Rr][Oo][Mm][[:space:]]+(.*)$ ]] || continue

		rest="${BASH_REMATCH[1]}"
		read -r -a tokens <<<"$rest"
		image=""
		alias=""
		idx=0
		while ((idx < ${#tokens[@]})); do
			token="${tokens[$idx]}"
			case "$token" in
			--*=*)
				idx=$((idx + 1))
				;;
			*)
				image="$token"
				idx=$((idx + 1))
				break
				;;
			esac
		done

		if ((idx + 1 < ${#tokens[@]})); then
			if [[ "${tokens[$idx]}" =~ ^[Aa][Ss]$ ]]; then
				alias="${tokens[$((idx + 1))]}"
				alias="${alias,,}"
			fi
		fi

		[[ -n "$image" ]] || continue
		image_lc="${image,,}"

		is_stage=0
		if [[ "$image_lc" == "scratch" ]]; then
			is_stage=1
		else
			for seen_alias in "${stage_aliases[@]+"${stage_aliases[@]}"}"; do
				if [[ "$image_lc" == "$seen_alias" ]]; then
					is_stage=1
					break
				fi
			done
		fi

		if ((is_stage == 0)); then
			if [[ "$image" == *'$'* ]]; then
				report "$file" "$line_no" "Dockerfile base image '$image' must be a literal @sha256 digest-pinned reference."
			elif [[ "$image_lc" == *":latest" || "$image_lc" == *":latest@"* ]]; then
				report "$file" "$line_no" "Floating ':latest' base image is not allowed in Dockerfile: '$image'."
			elif [[ ! "$image" =~ @sha256:[0-9a-fA-F]{64}$ ]]; then
				report "$file" "$line_no" "Dockerfile base image '$image' must be digest-pinned (@sha256:...)."
			fi
		fi

		if [[ -n "$alias" ]]; then
			stage_aliases+=("$alias")
		fi
	done <"$file"
}

# report writes to stderr, not to the file being read.
# shellcheck disable=SC2094
check_mise_toml() {
	local file="$1"
	local line line_no=0 inc ref section=""
	local inc_re='["'\''[:space:]=]((git|oci|zip)::[^]"'\''[:space:],]+)'
	local ref_re='[\?&]ref=([^&"'\''[:space:]]+)'
	local latest_tool_re='^[[:space:]]*[A-Za-z0-9_./:-]+[[:space:]]*=[[:space:]]*["'\'']?latest["'\'']?[[:space:]]*$'

	while IFS= read -r line || [[ -n "$line" ]]; do
		line_no=$((line_no + 1))
		line="${line%$'\r'}"
		[[ "$line" =~ ^[[:space:]]*# ]] && continue
		line="${line%%#*}"

		if [[ "$line" =~ ^[[:space:]]*\[([^\]]+)\] ]]; then
			section="${BASH_REMATCH[1]}"
			continue
		fi

		while [[ "$line" =~ $inc_re ]]; do
			inc="${BASH_REMATCH[1]}"
			line="${line#*"$inc"}"
			case "$inc" in
			git::*)
				if [[ "$inc" =~ $ref_re ]]; then
					ref="${BASH_REMATCH[1]}"
					if ! is_full_sha "$ref" && ! is_semver "$ref" && ! is_major_tag "$ref"; then
						report "$file" "$line_no" "mise.toml git include '$inc' must pin ?ref= to a full SHA or protected semver/major tag."
					fi
				else
					report "$file" "$line_no" "mise.toml git include '$inc' must pin ?ref= to a full SHA or protected semver/major tag."
				fi
				;;
			oci::*)
				if [[ "$inc" == *":latest"* || ! "$inc" =~ @sha256:[0-9a-fA-F]{64}$ ]]; then
					report "$file" "$line_no" "mise.toml OCI include '$inc' must be digest-pinned (@sha256:...)."
				fi
				;;
			zip::*)
				report "$file" "$line_no" "mise.toml zip include '$inc' is not pinned by digest; use a pinned git:: or oci:: include."
				;;
			esac
		done

		if [[ "$section" == "tools" || "$section" == tools.* ]]; then
			if [[ "$line" =~ $latest_tool_re ]]; then
				report "$file" "$line_no" "Floating 'latest' tool version is not allowed in mise.toml."
			fi
		fi
	done <"$file"
}

workflow_files=()
policy_files=()
docker_files=()
mise_files=()

while IFS= read -r -d '' path; do
	base="${path##*/}"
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
	mise.toml)
		mise_files+=("$root/$path")
		;;
	esac

	case "$base" in
	Dockerfile | Dockerfile.* | *.Dockerfile)
		docker_files+=("$root/$path")
		;;
	esac
done < <(git -C "$root" ls-files -z)

for path in "${workflow_files[@]}"; do
	check_uses "$path"
	check_images "$path"
done

for path in "${docker_files[@]}"; do
	check_dockerfile "$path"
done

for path in "${mise_files[@]}"; do
	check_mise_toml "$path"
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
