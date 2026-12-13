#!/usr/bin/env bash
set -euo pipefail

output="${1:-${RUN_MANIFEST_OUTPUT:-ci-tools.json}}"
mise_bin="${MISE_BIN:-./bin/mise}"

if ! command -v jq >/dev/null 2>&1; then
	printf '::error::jq is required; run this task through mise\n' >&2
	exit 1
fi

if [[ ! -x "$mise_bin" ]]; then
	printf '::error::mise executable not found at %s\n' "$mise_bin" >&2
	exit 1
fi

# shellcheck disable=SC2016 # jq variables and interpolation are intentional.
manifest_filter='
def active_version:
  [.value[] | select(.active == true) | .version] as $versions
  | if ($versions | length) == 0 then empty
    elif ($versions | length) == 1 then $versions[0]
    else error("tool \(.key) must have exactly one active version") end;

{
  schema_version: 1,
  tools: (to_entries | map({key: .key, value: active_version}) | sort_by(.key) | from_entries)
}
'

if [[ "$output" == "-" ]]; then
	"$mise_bin" ls --current --json | jq -e "$manifest_filter"
	exit 0
fi

tmp="$(mktemp "${output}.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

"$mise_bin" ls --current --json | jq -e "$manifest_filter" >"$tmp"
jq -e 'type == "object" and .schema_version == 1 and (.tools | type == "object")' "$tmp" >/dev/null
mv "$tmp" "$output"

printf 'run-manifest: wrote %s\n' "$output"
