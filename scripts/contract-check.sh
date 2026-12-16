#!/usr/bin/env bash
set -euo pipefail

root="${1:-.}"
mise_bin="${MISE_BIN:-./bin/mise}"

if [[ ! -d "$root" ]]; then
	printf '::error::Contract root does not exist: %s\n' "$root" >&2
	exit 1
fi
root="$(cd "$root" && pwd)"
cd "$root"

fail() {
	printf '::error::%s\n' "$*" >&2
	exit 1
}

if ! command -v jq >/dev/null 2>&1; then
	fail "jq is required; run this gate through mise"
fi

if [[ ! -x "./bin/mise" ]]; then
	fail "Missing committed mise wrapper at bin/mise. See docs/onboarding.md."
fi

if [[ ! -f "mise.toml" ]]; then
	fail "Missing mise.toml. See docs/onboarding.md."
fi

if [[ ! -f "mise.lock" ]]; then
	fail "Missing mise.lock. Run ./bin/mise lock and commit the result."
fi

if ! grep -Eq 'ci\.toml' < <(grep -Ev '^[[:space:]]*#' mise.toml || true); then
	fail "mise.toml must include the ci-gates baseline (mise/ci.toml). See docs/onboarding.md."
fi

if [[ ! -x "$mise_bin" ]]; then
	fail "mise executable not found at $mise_bin."
fi

if ! tasks_json="$("$mise_bin" tasks --json)"; then
	fail "Could not read mise tasks. Fix the mise configuration before retrying."
fi

if ! printf '%s' "$tasks_json" | jq -e 'type == "array"' >/dev/null 2>&1; then
	fail "mise tasks --json did not return a JSON array."
fi

task_names="$(printf '%s' "$tasks_json" | jq -r '.[].name')"

has_task() {
	grep -Fxq -- "$1" <<<"$task_names"
}

missing=()
for task in ci:build ci:test; do
	if ! has_task "$task"; then
		missing+=("$task")
	fi
done

if ((${#missing[@]} > 0)); then
	fail "Missing required ci:* task(s): ${missing[*]}. See docs/onboarding.md."
fi

github_output="${GITHUB_OUTPUT:-/dev/null}"
for task in ci:lint ci:package ci:scan-target; do
	case "$task" in
	ci:lint) key="has_lint" ;;
	ci:package) key="has_package" ;;
	ci:scan-target) key="has_scan_target" ;;
	*) fail "Internal error: unmapped optional task $task" ;;
	esac

	if has_task "$task"; then
		value="true"
	else
		value="false"
	fi
	printf '%s=%s\n' "$key" "$value" >>"$github_output"
done

printf 'contract-check: OK (ci:build, ci:test)\n'
