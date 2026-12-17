#!/usr/bin/env bats

load 'helpers'
load 'self-test-helpers'

setup() {
	manifest="$BATS_TEST_TMPDIR/fixtures.json"
	run_json="$BATS_TEST_TMPDIR/run.json"
	jobs_json="$BATS_TEST_TMPDIR/jobs.json"
	artifacts_json="$BATS_TEST_TMPDIR/artifacts.json"

	write_self_test_manifest "$manifest"
}

assert_fixture() {
	local fixture="$1"
	run bash "$REPO_ROOT/scripts/self-test-assert.sh" \
		"$manifest" "$fixture" "$run_json" "$jobs_json" "$artifacts_json"
}

@test "accepts a non-container run with absent container stages and expected artifacts" {
	write_self_test_run "$run_json" completed success
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success scan=success
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture app

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test-assert: app OK"* ]]
}

@test "accepts a container tag run with consumer verification and every artifact" {
	write_self_test_run "$run_json" completed success push
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=success attest=success verify=success publish=success \
		consumer-verify=success
	write_self_test_artifacts "$artifacts_json" \
		scan-results attest-results verify-results publish-results consumer-verify-results

	assert_fixture single-image

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test-assert: single-image OK"* ]]
}

@test "accepts a negative fixture that fails only the intended stage" {
	write_self_test_run "$run_json" completed failure workflow_dispatch
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=failure attest=skipped verify=skipped publish=skipped
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture negative-cve

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test-assert: negative-cve OK"* ]]
}

@test "accepts a pipeline that passes while consumer verification fails" {
	write_self_test_run "$run_json" completed failure push
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=success attest=success verify=success publish=success \
		consumer-verify=failure
	write_self_test_artifacts "$artifacts_json" \
		scan-results attest-results verify-results publish-results consumer-verify-results

	assert_fixture negative-consumer-verify

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test-assert: negative-consumer-verify OK"* ]]
}

@test "accepts an unprefixed consumer verification job name" {
	write_self_test_run "$run_json" completed success push
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=success attest=success verify=success publish=success \
		consumer-verify=success
	jq '.jobs |= map(if .name == "verify / verify" then .name = "verify" else . end)' \
		"$jobs_json" >"$jobs_json.tmp"
	mv "$jobs_json.tmp" "$jobs_json"
	write_self_test_artifacts "$artifacts_json" \
		scan-results attest-results verify-results publish-results consumer-verify-results

	assert_fixture single-image

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test-assert: single-image OK"* ]]
}

@test "rejects a missing required stage job" {
	write_self_test_run "$run_json" completed success
	write_self_test_jobs "$jobs_json" quality=success secret-scan=success scan=success
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture app

	[ "$status" -eq 1 ]
	[[ "$output" == *"stage 'build' expected 'success' but no job ran"* ]]
}

@test "rejects a wrong stage conclusion" {
	write_self_test_run "$run_json" completed failure push
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=success attest=success verify=success publish=skipped \
		consumer-verify=skipped
	write_self_test_artifacts "$artifacts_json" \
		scan-results attest-results verify-results publish-results consumer-verify-results

	assert_fixture single-image

	[ "$status" -eq 1 ]
	[[ "$output" == *"stage 'publish' expected 'success' but was 'skipped'"* ]]
	[[ "$output" == *"consumer verification expected 'success' but was 'skipped'"* ]]
}

@test "rejects an unexpected pipeline stage job" {
	write_self_test_run "$run_json" completed success
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success scan=success deploy=success
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture app

	[ "$status" -eq 1 ]
	[[ "$output" == *"unexpected pipeline stage 'deploy'"* ]]
}

@test "rejects missing and expired artifacts" {
	write_self_test_run "$run_json" completed success
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success scan=success
	write_self_test_artifacts "$artifacts_json" scan-results=true

	assert_fixture app

	[ "$status" -eq 1 ]
	[[ "$output" == *"missing expected artifact 'scan-results'"* ]]
}

@test "rejects consumer verification that runs when it should not" {
	write_self_test_run "$run_json" completed success
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success scan=success \
		consumer-verify=success
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture app

	[ "$status" -eq 1 ]
	[[ "$output" == *"consumer verification expected not to run but was 'success'"* ]]
}

@test "rejects a missing consumer verification job" {
	write_self_test_run "$run_json" completed success push
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=success attest=success verify=success publish=success
	write_self_test_artifacts "$artifacts_json" \
		scan-results attest-results verify-results publish-results consumer-verify-results

	assert_fixture single-image

	[ "$status" -eq 1 ]
	[[ "$output" == *"consumer verification expected 'success' but no verify job ran"* ]]
}

@test "rejects an incomplete run" {
	write_self_test_run "$run_json" in_progress success
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success scan=success
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture app

	[ "$status" -eq 1 ]
	[[ "$output" == *"run is not completed: 'in_progress'"* ]]
}

@test "rejects overall run conclusion that does not match expected stage results" {
	write_self_test_run "$run_json" completed success workflow_dispatch
	write_self_test_jobs "$jobs_json" \
		quality=success secret-scan=success build=success image=success \
		scan=failure attest=skipped verify=skipped publish=skipped
	write_self_test_artifacts "$artifacts_json" scan-results

	assert_fixture negative-cve

	[ "$status" -eq 1 ]
	[[ "$output" == *"run conclusion expected 'failure' but was 'success'"* ]]
}

@test "rejects a fixture missing from the manifest" {
	write_self_test_run "$run_json" completed success
	write_self_test_jobs "$jobs_json" quality=success
	write_self_test_artifacts "$artifacts_json"

	assert_fixture missing-fixture

	[ "$status" -eq 1 ]
	[[ "$output" == *"fixture 'missing-fixture' is not listed in the manifest"* ]]
}
