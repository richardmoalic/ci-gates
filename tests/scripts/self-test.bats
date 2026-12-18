#!/usr/bin/env bats

load 'helpers'
load 'self-test-helpers'

setup() {
	remote="$BATS_TEST_TMPDIR/fixtures-remote.git"
	seed="$BATS_TEST_TMPDIR/seed"
	fake_bin="$BATS_TEST_TMPDIR/fake-bin"
	fake_dir="$BATS_TEST_TMPDIR/fake-gh"
	manifest="$BATS_TEST_TMPDIR/fixtures.json"
	old_sha="$(printf '1%.0s' {1..40})"
	candidate_sha="$(printf '2%.0s' {1..40})"

	write_self_test_manifest "$manifest"
	mkdir -p "$fake_bin" "$fake_dir"

	write_fake_gh "$fake_bin/gh"
	chmod +x "$fake_bin/gh"

	write_self_test_jobs "$fake_dir/jobs-app.json" \
		quality=success secret-scan=success build=success scan=success
	write_self_test_artifacts "$fake_dir/artifacts-app.json" scan-results

	write_self_test_jobs "$fake_dir/jobs-single-image.json" \
		quality=success secret-scan=success build=success image=success \
		scan=success attest=success verify=success publish=success \
		consumer-verify=success
	write_self_test_artifacts "$fake_dir/artifacts-single-image.json" \
		scan-results attest-results verify-results publish-results consumer-verify-results

	write_self_test_jobs "$fake_dir/jobs-negative-cve.json" \
		quality=success secret-scan=success build=success image=success \
		scan=failure attest=skipped verify=skipped publish=skipped
	write_self_test_artifacts "$fake_dir/artifacts-negative-cve.json" scan-results

	write_self_test_jobs "$fake_dir/jobs-negative-lock.json" \
		quality=failure secret-scan=skipped build=skipped image=skipped \
		scan=skipped attest=skipped verify=skipped publish=skipped
	write_self_test_artifacts "$fake_dir/artifacts-negative-lock.json"

	git init --quiet --bare "$remote"
	git --git-dir="$remote" symbolic-ref HEAD refs/heads/main
	git init --quiet -b main "$seed"
	git -C "$seed" config user.email "fixture@example.invalid"
	git -C "$seed" config user.name "fixture"
	printf '# Fixture metadata\n' >"$seed/README.md"
	printf 'metadata only\n' >"$seed/METADATA.md"
	git -C "$seed" add README.md METADATA.md
	git -C "$seed" commit --quiet -m "docs: fixture metadata"

	write_fixture_branch app pipeline-noncontainer.yml
	write_fixture_branch single-image pipeline.yml true
	write_fixture_branch negative-cve pipeline.yml
	write_fixture_branch negative-lock pipeline-noncontainer.yml

	git -C "$seed" remote add origin "$remote"
	git -C "$seed" push --quiet origin main app single-image negative-cve negative-lock

	common_env=(
		"FIXTURES_REPOSITORY=richardmoalic/ci-gates-fixtures"
		"PLATFORM_REPOSITORY=richardmoalic/ci-gates"
		"CANDIDATE_SHA=$candidate_sha"
		"FIXTURES_CLONE_URL=$remote"
		"SELF_TEST_WORKDIR=$BATS_TEST_TMPDIR/work"
		"SELF_TEST_RUN_ID=testrun"
		"SELF_TEST_POLL_INTERVAL=0"
		"SELF_TEST_POLL_ATTEMPTS=1"
		"GH_BIN=$fake_bin/gh"
		"FAKE_GH_DIR=$fake_dir"
		"FAKE_REMOTE=$remote"
		"FAKE_MANIFEST=$manifest"
		"GITHUB_STEP_SUMMARY=$BATS_TEST_TMPDIR/summary.md"
	)
}

write_fixture_branch() {
	local branch="$1"
	local workflow="$2"
	local consumer_verify="${3:-false}"

	git -C "$seed" switch --quiet -c "$branch" main
	rm -f "$seed/METADATA.md"
	mkdir -p "$seed/.github/workflows" "$seed/bin"

	cat >"$seed/.github/workflows/ci.yml" <<YAML
name: ci
on:
  pull_request:
  push:
    branches: [$branch]
  workflow_dispatch:
jobs:
  ci:
    uses: richardmoalic/ci-gates/.github/workflows/${workflow}@${old_sha}
YAML
	if [[ "$consumer_verify" == "true" ]]; then
		cat >>"$seed/.github/workflows/ci.yml" <<YAML
  verify:
    uses: richardmoalic/ci-gates/.github/workflows/consumer-verify.yml@${old_sha}
YAML
	fi

	cat >"$seed/mise.toml" <<TOML
include = [
  "git::https://github.com/richardmoalic/ci-gates.git//mise/ci.toml?ref=${old_sha}",
]

[tasks."ci:build"]
run = "true"
TOML

	cat >"$seed/bin/mise" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${FAKE_MISE_LOG:-}" ]]; then
	printf '%s\n' "$*" >>"$FAKE_MISE_LOG"
fi

lockfile="$(dirname "$0")/../mise.lock"
if [[ "${1:-}" == "lock" && "${2:-}" == "--check" ]]; then
	grep -qx 'lock-state=synced' "$lockfile"
	exit $?
fi
if [[ "${1:-}" == "lock" ]]; then
	printf 'lock-state=synced\n' >"$lockfile"
	exit 0
fi
exit 1
SH
	chmod +x "$seed/bin/mise"
	printf 'lock-state=dirty\n' >"$seed/mise.lock"

	git -C "$seed" add .
	git -C "$seed" commit --quiet -m "chore: fixture ${branch}"
}

write_fake_gh() {
	local path="$1"

	cat >"$path" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

dir="${FAKE_GH_DIR:?}"
fixture="${FAKE_FIXTURE:-app}"
remote="${FAKE_REMOTE:?}"
event="${FAKE_EVENT:-pull_request}"
run_id="${SELF_TEST_RUN_ID:-testrun}"
run_number=4242

if [[ "$event" == "push" ]]; then
	ref="refs/tags/${fixture}-e2e-${run_id}"
else
	ref="refs/heads/e2e/${run_id}/${fixture}"
fi

head_sha="$(git --git-dir="$remote" rev-parse --verify --quiet "$ref" || true)"
printf '%s\n' "$*" >>"$dir/gh.log"

capture_ref() {
	local tmp="$dir/capture.$$"
	if git --git-dir="$remote" show "${ref}:.github/workflows/ci.yml" >"$tmp" 2>/dev/null; then
		mv "$tmp" "$dir/workflow.yml"
	else
		rm -f "$tmp"
	fi
	if git --git-dir="$remote" show "${ref}:mise.toml" >"$tmp" 2>/dev/null; then
		mv "$tmp" "$dir/mise.toml"
	else
		rm -f "$tmp"
	fi
	if git --git-dir="$remote" show "${ref}:mise.lock" >"$tmp" 2>/dev/null; then
		mv "$tmp" "$dir/mise.lock"
	else
		rm -f "$tmp"
	fi
	if git --git-dir="$remote" rev-parse --verify --quiet "${ref}^" >"$dir/commit-parent.txt" 2>/dev/null; then
		:
	else
		rm -f "$dir/commit-parent.txt"
	fi
	if git --git-dir="$remote" ls-tree -r --name-only "$ref" >"$dir/tree-files.txt" 2>/dev/null; then
		:
	else
		rm -f "$dir/tree-files.txt"
	fi
	git --git-dir="$remote" log -1 --format=%s "$ref" >"$dir/commit-subject.txt" 2>/dev/null || true
}
if [[ -n "$head_sha" ]]; then
	capture_ref
fi

method=GET
jq_expr=""
url=""
if [[ "${1:-}" == "api" ]]; then
	shift
fi
while (($#)); do
	case "$1" in
	--method)
		method="${2:-}"
		shift 2
		;;
	--jq)
		jq_expr="${2:-}"
		shift 2
		;;
	-f | -F)
		shift 2
		;;
	*)
		url="$1"
		shift
		;;
	esac
done

if [[ "$url" == *"/contents/fixtures.json"* ]]; then
	content="$(base64 -w0 "${FAKE_MANIFEST:?}")"
	if [[ "$jq_expr" == ".content" ]]; then
		printf '%s' "$content"
	else
		jq -n --arg content "$content" '{content: $content}'
	fi
	exit 0
fi

if [[ "$url" == *"/actions/workflows/ci.yml/runs?"* ]]; then
	if [[ "${FAKE_GH_FAIL_RUN_LOOKUP:-false}" == "true" ]]; then
		printf 'simulated GitHub API outage\n' >&2
		exit 1
	fi
	jq -n --argjson id "$run_number" --arg sha "$head_sha" --arg event "$event" \
		'{workflow_runs: [{id: $id, head_sha: $sha, event: $event}]}'
	exit 0
fi

if [[ "$url" == *"/actions/workflows/ci.yml/dispatches" ]]; then
	printf '{"workflow_run_id":%s}\n' "$run_number"
	exit 0
fi

if [[ "$url" == *"/pulls" && "$method" == "POST" ]]; then
	printf '{"number":42}\n'
	exit 0
fi

if [[ "$url" == *"/pulls/42" && "$method" == "PATCH" ]]; then
	printf '{}\n'
	exit 0
fi

if [[ "$url" == *"/actions/runs/${run_number}/jobs?per_page=100" ]]; then
	cat "$dir/jobs-${fixture}.json"
	exit 0
fi

if [[ "$url" == *"/actions/runs/${run_number}/artifacts?per_page=100" ]]; then
	cat "$dir/artifacts-${fixture}.json"
	exit 0
fi

if [[ "$url" == "repos/richardmoalic/ci-gates-fixtures/actions/runs/${run_number}" ]]; then
	conclusion=success
	case "$fixture" in
	negative-*)
		conclusion=failure
		;;
	esac
	jq -n --arg conclusion "$conclusion" --arg event "$event" --arg sha "$head_sha" \
		--arg url "https://example.invalid/actions/runs/${run_number}" \
		'{status: "completed", conclusion: $conclusion, event: $event, head_sha: $sha, html_url: $url}'
	exit 0
fi

printf 'unexpected fake gh invocation: %s\n' "$*" >&2
exit 1
SH
}

@test "dry-run selects runnable fixtures, skips planned fixtures, and maps triggers" {
	run env "${common_env[@]}" \
		SELF_TEST_DRY_RUN=true \
		FAKE_FIXTURE=app \
		FAKE_EVENT=pull_request \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *$'app\tpr\tapp'* ]]
	[[ "$output" == *$'single-image\ttag\tsingle-image'* ]]
	[[ "$output" == *$'negative-cve\tdispatch\tnegative-cve'* ]]
	[[ "$output" == *$'negative-lock\tpr\tnegative-lock'* ]]
	[[ "$output" == *$'negative-consumer-verify\ttag\tnegative-consumer-verify'* ]]
	[[ "$output" != *"planned-extra"* ]]
}

@test "dry-run rejects an explicitly requested planned fixture" {
	run env "${common_env[@]}" \
		SELF_TEST_DRY_RUN=true \
		SELF_TEST_FIXTURES=planned-extra \
		FAKE_FIXTURE=app \
		FAKE_EVENT=pull_request \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"requested fixture 'planned-extra' is not runnable"* ]]
}

@test "runs app through a pull request, rewrites pins, syncs the lockfile, and cleans up" {
	mise_log="$BATS_TEST_TMPDIR/mise-app.log"

	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=app \
		FAKE_FIXTURE=app \
		FAKE_EVENT=pull_request \
		FAKE_MISE_LOG="$mise_log" \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test: all 1 fixture self-test(s) passed"* ]]

	grep -Fq ".github/workflows/pipeline-noncontainer.yml@${candidate_sha}" "$fake_dir/workflow.yml"
	! grep -Fq "$old_sha" "$fake_dir/workflow.yml"
	grep -Fq "?ref=${candidate_sha}" "$fake_dir/mise.toml"
	! grep -Fq "$old_sha" "$fake_dir/mise.toml"
	grep -qx 'lock-state=synced' "$fake_dir/mise.lock"
	[ "$(cat "$fake_dir/commit-subject.txt")" = "test: self-test app testrun" ]

	grep -Fxq 'lock --check' "$mise_log"
	grep -Fxq 'lock' "$mise_log"
	grep -Fq 'api --method POST repos/richardmoalic/ci-gates-fixtures/pulls' "$fake_dir/gh.log"
	grep -Fq 'head=e2e/testrun/app' "$fake_dir/gh.log"
	grep -Fq 'base=main' "$fake_dir/gh.log"
	grep -Fq 'api --method PATCH repos/richardmoalic/ci-gates-fixtures/pulls/42 -f state=closed' "$fake_dir/gh.log"

	run git --git-dir="$remote" show-ref --verify --quiet refs/heads/e2e/testrun/app
	[ "$status" -ne 0 ]
	grep -Fq '| `app` | `pr` |' "$BATS_TEST_TMPDIR/summary.md"
	grep -Fq '| pass |' "$BATS_TEST_TMPDIR/summary.md"
}

@test "bases pull-request fixtures on metadata main with the fixture tree applied" {
	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=app \
		FAKE_FIXTURE=app \
		FAKE_EVENT=pull_request \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 0 ]

	main_sha="$(git --git-dir="$remote" rev-parse refs/heads/main)"
	app_sha="$(git --git-dir="$remote" rev-parse refs/heads/app)"
	parent_sha="$(cat "$fake_dir/commit-parent.txt")"

	[ "$parent_sha" = "$main_sha" ]
	[ "$parent_sha" != "$app_sha" ]
	run grep -Fxq 'METADATA.md' "$fake_dir/tree-files.txt"
	[ "$status" -ne 0 ]
	grep -Fxq 'mise.toml' "$fake_dir/tree-files.txt"
	grep -Fq ".github/workflows/pipeline-noncontainer.yml@${candidate_sha}" "$fake_dir/workflow.yml"
	grep -Fq 'base=main' "$fake_dir/gh.log"
}

@test "runs single-image through a protected E2E tag and retains the write-once tag" {
	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=single-image \
		FAKE_FIXTURE=single-image \
		FAKE_EVENT=push \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"retaining write-once E2E tag single-image-e2e-testrun"* ]]
	[[ "$output" == *"self-test: single-image passed"* ]]

	grep -Fq ".github/workflows/pipeline.yml@${candidate_sha}" "$fake_dir/workflow.yml"
	grep -Fq ".github/workflows/consumer-verify.yml@${candidate_sha}" "$fake_dir/workflow.yml"
	! grep -Fq "$old_sha" "$fake_dir/workflow.yml"
	grep -Fq "?ref=${candidate_sha}" "$fake_dir/mise.toml"
	grep -qx 'lock-state=synced' "$fake_dir/mise.lock"
	! grep -Fq 'POST repos/richardmoalic/ci-gates-fixtures/pulls' "$fake_dir/gh.log"

	git --git-dir="$remote" show-ref --verify --quiet refs/tags/single-image-e2e-testrun
	run git --git-dir="$remote" show-ref --verify --quiet refs/heads/e2e/testrun/single-image
	[ "$status" -ne 0 ]
	grep -Fq '| `single-image` | `tag` |' "$BATS_TEST_TMPDIR/summary.md"
}

@test "refuses to reuse an existing write-once E2E tag and cleans up the branch" {
	existing_sha="$(git --git-dir="$remote" rev-parse refs/heads/single-image)"
	git --git-dir="$remote" tag single-image-e2e-testrun "$existing_sha"

	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=single-image \
		FAKE_FIXTURE=single-image \
		FAKE_EVENT=push \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"E2E tag single-image-e2e-testrun already exists"* ]]
	[ "$(git --git-dir="$remote" rev-parse refs/tags/single-image-e2e-testrun)" = "$existing_sha" ]
	run git --git-dir="$remote" show-ref --verify --quiet refs/heads/e2e/testrun/single-image
	[ "$status" -ne 0 ]
}

@test "dispatches a non-publishing container fixture on its protected ephemeral branch" {
	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=negative-cve \
		FAKE_FIXTURE=negative-cve \
		FAKE_EVENT=workflow_dispatch \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test: negative-cve passed"* ]]
	grep -Fq 'api --method POST repos/richardmoalic/ci-gates-fixtures/actions/workflows/ci.yml/dispatches -f ref=e2e/testrun/negative-cve -F return_run_details=true' "$fake_dir/gh.log"

	run git --git-dir="$remote" show-ref --verify --quiet refs/heads/e2e/testrun/negative-cve
	[ "$status" -ne 0 ]
	run git --git-dir="$remote" show-ref --verify --quiet refs/tags/negative-cve-e2e-testrun
	[ "$status" -ne 0 ]
	grep -Fq '| `negative-cve` | `dispatch` |' "$BATS_TEST_TMPDIR/summary.md"
}

@test "does not regenerate the lockfile for a negative-lock fixture" {
	mise_log="$BATS_TEST_TMPDIR/mise-negative-lock.log"

	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=negative-lock \
		FAKE_FIXTURE=negative-lock \
		FAKE_EVENT=pull_request \
		FAKE_MISE_LOG="$mise_log" \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"self-test: negative-lock passed"* ]]
	[ ! -e "$mise_log" ]
	grep -qx 'lock-state=dirty' "$fake_dir/mise.lock"
	grep -Fq 'api --method PATCH repos/richardmoalic/ci-gates-fixtures/pulls/42 -f state=closed' "$fake_dir/gh.log"
	grep -Fq '| `negative-lock` | `pr` |' "$BATS_TEST_TMPDIR/summary.md"
}

@test "reports workflow-run lookup failures and cleans up the ephemeral branch and PR" {
	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=app \
		FAKE_FIXTURE=app \
		FAKE_EVENT=pull_request \
		FAKE_GH_FAIL_RUN_LOOKUP=true \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"could not list workflow runs for pull_request@"* ]]
	[[ "$output" == *"self-test: one or more fixture self-tests failed"* ]]
	grep -Fq 'api --method PATCH repos/richardmoalic/ci-gates-fixtures/pulls/42 -f state=closed' "$fake_dir/gh.log"
	run git --git-dir="$remote" show-ref --verify --quiet refs/heads/e2e/testrun/app
	[ "$status" -ne 0 ]
}

@test "reports assertion failures and still closes the PR and deletes the branch" {
	write_self_test_jobs "$fake_dir/jobs-app.json" quality=success secret-scan=success scan=success

	run env "${common_env[@]}" \
		SELF_TEST_FIXTURES=app \
		FAKE_FIXTURE=app \
		FAKE_EVENT=pull_request \
		bash "$REPO_ROOT/scripts/self-test.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"stage 'build' expected 'success' but no job ran"* ]]
	[[ "$output" == *"self-test: one or more fixture self-tests failed"* ]]
	grep -Fq 'api --method PATCH repos/richardmoalic/ci-gates-fixtures/pulls/42 -f state=closed' "$fake_dir/gh.log"
	run git --git-dir="$remote" show-ref --verify --quiet refs/heads/e2e/testrun/app
	[ "$status" -ne 0 ]
	grep -Fq '| `app` | `pr` |' "$BATS_TEST_TMPDIR/summary.md"
	grep -Fq '| fail |' "$BATS_TEST_TMPDIR/summary.md"
}
