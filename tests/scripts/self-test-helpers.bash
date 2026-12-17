#!/usr/bin/env bash

# Shared fixtures for the self-test harness bats files.

write_self_test_manifest() {
	local path="$1"
	cat >"$path" <<'JSON'
{
  "schema_version": 2,
  "fixtures": [
    {
      "id": "app",
      "branch": "app",
      "status": "bootstrap",
      "kind": "positive",
      "has_image": false,
      "expected_failure": null,
      "expected_jobs": {
        "quality": "success",
        "secret-scan": "success",
        "build": "success",
        "image": "skipped",
        "scan": "success",
        "attest": "skipped",
        "verify": "skipped",
        "publish": "skipped"
      },
      "expected_consumer_verify": "not_run",
      "expected_artifacts": ["scan-results"]
    },
    {
      "id": "single-image",
      "branch": "single-image",
      "status": "active",
      "kind": "positive",
      "has_image": true,
      "expected_failure": null,
      "expected_jobs": {
        "quality": "success",
        "secret-scan": "success",
        "build": "success",
        "image": "success",
        "scan": "success",
        "attest": "success",
        "verify": "success",
        "publish": "success"
      },
      "expected_consumer_verify": "success",
      "expected_artifacts": [
        "scan-results",
        "attest-results",
        "verify-results",
        "publish-results",
        "consumer-verify-results"
      ]
    },
    {
      "id": "negative-cve",
      "branch": "negative-cve",
      "status": "active",
      "kind": "negative",
      "has_image": true,
      "expected_failure": "scan",
      "expected_jobs": {
        "quality": "success",
        "secret-scan": "success",
        "build": "success",
        "image": "success",
        "scan": "failure",
        "attest": "skipped",
        "verify": "skipped",
        "publish": "skipped"
      },
      "expected_consumer_verify": "not_run",
      "expected_artifacts": ["scan-results"]
    },
    {
      "id": "negative-lock",
      "branch": "negative-lock",
      "status": "active",
      "kind": "negative",
      "has_image": false,
      "expected_failure": "quality",
      "expected_jobs": {
        "quality": "failure",
        "secret-scan": "skipped",
        "build": "skipped",
        "image": "skipped",
        "scan": "skipped",
        "attest": "skipped",
        "verify": "skipped",
        "publish": "skipped"
      },
      "expected_consumer_verify": "not_run",
      "expected_artifacts": []
    },
    {
      "id": "negative-consumer-verify",
      "branch": "negative-consumer-verify",
      "status": "active",
      "kind": "verification",
      "has_image": true,
      "expected_failure": "consumer-verify",
      "expected_jobs": {
        "quality": "success",
        "secret-scan": "success",
        "build": "success",
        "image": "success",
        "scan": "success",
        "attest": "success",
        "verify": "success",
        "publish": "success"
      },
      "expected_consumer_verify": "failure",
      "expected_artifacts": [
        "scan-results",
        "attest-results",
        "verify-results",
        "publish-results",
        "consumer-verify-results"
      ]
    },
    {
      "id": "planned-extra",
      "branch": "planned-extra",
      "status": "planned",
      "kind": "positive",
      "has_image": false,
      "expected_failure": null,
      "expected_jobs": {
        "quality": "success",
        "secret-scan": "success",
        "build": "success",
        "image": "skipped",
        "scan": "success",
        "attest": "skipped",
        "verify": "skipped",
        "publish": "skipped"
      },
      "expected_consumer_verify": "not_run",
      "expected_artifacts": ["scan-results"]
    }
  ]
}
JSON
}

write_self_test_run() {
	local path="$1"
	local status="$2"
	local conclusion="$3"
	local event="${4:-pull_request}"
	local head_sha="${5:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
	local html_url="${6:-https://example.invalid/actions/runs/4242}"

	jq -n \
		--arg status "$status" \
		--arg conclusion "$conclusion" \
		--arg event "$event" \
		--arg head_sha "$head_sha" \
		--arg html_url "$html_url" \
		'{
			status: $status,
			conclusion: $conclusion,
			event: $event,
			head_sha: $head_sha,
			html_url: $html_url
		}' >"$path"
}

write_self_test_jobs() {
	local path="$1"
	shift
	local jobs='[]'
	local entry stage conclusion name

	for entry in "$@"; do
		stage="${entry%%=*}"
		conclusion="${entry#*=}"
		case "$stage" in
		consumer-verify)
			name="verify / verify"
			;;
		publish)
			if [[ "$conclusion" == "skipped" ]]; then
				name="ci / publish"
			else
				name="ci / publish / publish"
			fi
			;;
		*)
			name="ci / ${stage} / ${stage}"
			;;
		esac

		jobs="$(
			jq -c \
				--arg name "$name" \
				--arg conclusion "$conclusion" \
				'. + [{name: $name, status: "completed", conclusion: $conclusion}]' <<<"$jobs"
		)"
	done

	jq -n --argjson jobs "$jobs" '{total_count: ($jobs | length), jobs: $jobs}' >"$path"
}

write_self_test_artifacts() {
	local path="$1"
	shift
	local artifacts='[]'
	local entry name expired

	for entry in "$@"; do
		name="${entry%%=*}"
		expired="false"
		if [[ "$entry" == *=* ]]; then
			expired="${entry#*=}"
		fi
		artifacts="$(
			jq -c \
				--arg name "$name" \
				--argjson expired "$expired" \
				'. + [{name: $name, expired: $expired}]' <<<"$artifacts"
		)"
	done

	jq -n --argjson artifacts "$artifacts" \
		'{total_count: ($artifacts | length), artifacts: $artifacts}' >"$path"
}
