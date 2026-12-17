#!/usr/bin/env bash
set -euo pipefail

manifest="${1:-}"
fixture_id="${2:-}"
run_json="${3:-}"
jobs_json="${4:-}"
artifacts_json="${5:-}"

fail_fatal() {
	printf '::error::self-test-assert: %s\n' "$*" >&2
	exit 1
}

record_error() {
	printf '::error::self-test-assert: %s\n' "$*" >&2
	errors=$((errors + 1))
}

[[ -n "$manifest" && -n "$fixture_id" && -n "$run_json" && -n "$jobs_json" && -n "$artifacts_json" ]] ||
	fail_fatal "usage: self-test-assert.sh <manifest> <fixture-id> <run-json> <jobs-json> <artifacts-json>"

command -v jq >/dev/null 2>&1 || fail_fatal "jq is required; run this harness through mise"

for file in "$manifest" "$run_json" "$jobs_json" "$artifacts_json"; do
	[[ -f "$file" ]] || fail_fatal "input file not found: $file"
	jq -e . "$file" >/dev/null 2>&1 || fail_fatal "input file is not valid JSON: $file"
done

fixture="$(jq -c --arg id "$fixture_id" '.fixtures[] | select(.id == $id)' "$manifest")" ||
	fail_fatal "fixture manifest could not be read"
[[ -n "$fixture" ]] || fail_fatal "fixture '$fixture_id' is not listed in the manifest"

# Accept either the raw GitHub API response or the already-extracted array.
jobs="$(jq -c 'if type == "object" and has("jobs") then .jobs else . end' "$jobs_json")"
artifacts="$(jq -c 'if type == "object" and has("artifacts") then .artifacts else . end' "$artifacts_json")"
jq -e 'type == "array"' >/dev/null <<<"$jobs" || fail_fatal "jobs input must be an array or an API object with .jobs"
jq -e 'type == "array"' >/dev/null <<<"$artifacts" || fail_fatal "artifacts input must be an array or an API object with .artifacts"

errors=0
stages=(quality secret-scan build image scan attest verify publish)

unexpected_stages="$(
	jq -r --argjson allowed '["quality", "secret-scan", "build", "image", "scan", "attest", "verify", "publish"]' '
		[
			.[]
			| (.name // "")
			| select(test("^ci / [^ /]+"))
			| capture("^ci / (?<stage>[^ /]+)").stage
		]
		| unique
		| .[]
		| select(. as $stage | ($allowed | index($stage)) == null)
	' <<<"$jobs"
)"
if [[ -n "$unexpected_stages" ]]; then
	while IFS= read -r stage; do
		[[ -n "$stage" ]] && record_error "fixture '$fixture_id' has unexpected pipeline stage '$stage'"
	done <<<"$unexpected_stages"
fi

for stage in "${stages[@]}"; do
	expected="$(jq -r --arg stage "$stage" '.expected_jobs[$stage] // ""' <<<"$fixture")"
	case "$expected" in
	success | failure | skipped) ;;
	*) fail_fatal "fixture '$fixture_id' has invalid expected conclusion for '$stage': '$expected'" ;;
	esac

	actual="$(
		jq -r --arg stage "$stage" '
			[
				.[]
				| select(
					(.name // "") == ("ci / " + $stage)
					or ((.name // "") | startswith("ci / " + $stage + " /"))
				)
				| (.conclusion // "")
			]
			| if length == 0 then "__missing__"
			  elif length == 1 then .[0]
			  else "duplicate" end
		' <<<"$jobs"
	)"

	case "$actual" in
	__missing__)
		if [[ "$expected" != "skipped" ]]; then
			record_error "fixture '$fixture_id' stage '$stage' expected '$expected' but no job ran"
		fi
		;;
	duplicate)
		record_error "fixture '$fixture_id' stage '$stage' matched multiple jobs"
		;;
	*)
		if [[ "$actual" != "$expected" ]]; then
			record_error "fixture '$fixture_id' stage '$stage' expected '$expected' but was '$actual'"
		fi
		;;
	esac
done

expected_consumer_verify="$(jq -r '.expected_consumer_verify // ""' <<<"$fixture")"
consumer_verify_conclusions="$(
	jq -r '
		[
			.[]
			| select(
				(.name // "") == "verify"
				or ((.name // "") | startswith("verify /"))
			)
			| (.conclusion // "")
		]
		| .[]
	' <<<"$jobs"
)"
consumer_verify_count=0
while IFS= read -r conclusion; do
	[[ -n "$conclusion" ]] || continue
	consumer_verify_count=$((consumer_verify_count + 1))
	if [[ "$expected_consumer_verify" == "not_run" ]]; then
		if [[ "$conclusion" != "skipped" ]]; then
			record_error "fixture '$fixture_id' consumer verification expected not to run but was '$conclusion'"
		fi
	elif [[ "$conclusion" != "$expected_consumer_verify" ]]; then
		record_error "fixture '$fixture_id' consumer verification expected '$expected_consumer_verify' but was '$conclusion'"
	fi
done <<<"$consumer_verify_conclusions"

case "$expected_consumer_verify" in
not_run) ;;
success | failure)
	if ((consumer_verify_count == 0)); then
		record_error "fixture '$fixture_id' consumer verification expected '$expected_consumer_verify' but no verify job ran"
	elif ((consumer_verify_count > 1)); then
		record_error "fixture '$fixture_id' matched multiple consumer verification jobs"
	fi
	;;
*) fail_fatal "fixture '$fixture_id' has invalid expected_consumer_verify: '$expected_consumer_verify'" ;;
esac

while IFS= read -r artifact; do
	[[ -n "$artifact" ]] || continue
	if ! jq -e --arg name "$artifact" '.[] | select((.name // "") == $name and .expired != true)' >/dev/null <<<"$artifacts"; then
		record_error "fixture '$fixture_id' is missing expected artifact '$artifact'"
	fi
done < <(jq -r '.expected_artifacts[]?' <<<"$fixture")

run_status="$(jq -r '.status // ""' "$run_json")"
run_conclusion="$(jq -r '.conclusion // ""' "$run_json")"
run_url="$(jq -r '.html_url // ""' "$run_json")"
[[ "$run_status" == "completed" ]] || record_error "fixture '$fixture_id' run is not completed: '$run_status'"

expected_run_conclusion="success"
if jq -e '.expected_jobs | to_entries | any(.value == "failure")' >/dev/null <<<"$fixture"; then
	expected_run_conclusion="failure"
fi
if [[ "$expected_consumer_verify" == "failure" ]]; then
	expected_run_conclusion="failure"
fi
if [[ "$run_conclusion" != "$expected_run_conclusion" ]]; then
	record_error "fixture '$fixture_id' run conclusion expected '$expected_run_conclusion' but was '$run_conclusion'"
fi

if ((errors > 0)); then
	printf '::error::self-test-assert: fixture %s failed %d assertion(s)\n' "$fixture_id" "$errors" >&2
	exit 1
fi

printf 'self-test-assert: %s OK' "$fixture_id"
if [[ -n "$run_url" ]]; then
	printf ' (%s)' "$run_url"
fi
printf '\n'
