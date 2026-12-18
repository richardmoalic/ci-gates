#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
assert_script="$script_dir/self-test-assert.sh"

fixtures_repository="${FIXTURES_REPOSITORY:-}"
fixtures_default_branch="${FIXTURES_DEFAULT_BRANCH:-main}"
platform_repository="${PLATFORM_REPOSITORY:-${GITHUB_REPOSITORY:-}}"
candidate_sha="${CANDIDATE_SHA:-${GITHUB_SHA:-}}"
fixtures_token="${FIXTURES_TOKEN:-}"
fixtures_clone_url="${FIXTURES_CLONE_URL:-}"
fixtures_filter="${SELF_TEST_FIXTURES:-}"
run_id="${SELF_TEST_RUN_ID:-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}}"
poll_interval="${SELF_TEST_POLL_INTERVAL:-10}"
poll_attempts="${SELF_TEST_POLL_ATTEMPTS:-90}"
skip_lock_sync="${SELF_TEST_SKIP_LOCK_SYNC:-false}"
dry_run="${SELF_TEST_DRY_RUN:-false}"
gh_bin="${GH_BIN:-gh}"
git_bin="${GIT_BIN:-git}"
base_dir="${SELF_TEST_WORKDIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}}"

fail() {
	printf '::error::self-test: %s\n' "$*" >&2
	exit 1
}

warn() {
	printf '::warning::self-test: %s\n' "$*" >&2
}

note() {
	printf 'self-test: %s\n' "$*"
}

[[ -n "$fixtures_repository" ]] || fail "FIXTURES_REPOSITORY is required"
[[ "$fixtures_repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
	fail "FIXTURES_REPOSITORY must be owner/repository: $fixtures_repository"
[[ -n "$platform_repository" ]] || fail "PLATFORM_REPOSITORY or GITHUB_REPOSITORY is required"
[[ "$platform_repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
	fail "PLATFORM_REPOSITORY must be owner/repository: $platform_repository"
[[ "$candidate_sha" =~ ^[0-9a-f]{40}$ ]] ||
	fail "CANDIDATE_SHA or GITHUB_SHA must be a 40-character lowercase git SHA: $candidate_sha"
[[ "$poll_interval" =~ ^[0-9]+$ ]] || fail "SELF_TEST_POLL_INTERVAL must be a non-negative integer"
[[ "$poll_attempts" =~ ^[1-9][0-9]*$ ]] || fail "SELF_TEST_POLL_ATTEMPTS must be a positive integer"
[[ "$dry_run" == "true" || "$dry_run" == "false" ]] || fail "SELF_TEST_DRY_RUN must be true or false"
[[ "$skip_lock_sync" == "true" || "$skip_lock_sync" == "false" ]] ||
	fail "SELF_TEST_SKIP_LOCK_SYNC must be true or false"

command -v jq >/dev/null 2>&1 || fail "jq is required; run this harness through mise"
command -v base64 >/dev/null 2>&1 || fail "base64 is required"
command -v "$gh_bin" >/dev/null 2>&1 || fail "gh is required; run this harness through mise"
command -v "$git_bin" >/dev/null 2>&1 || fail "git is required"
[[ -f "$assert_script" ]] || fail "assertion script not found: $assert_script"

gh_run() {
	if [[ -n "$fixtures_token" ]]; then
		GH_TOKEN="$fixtures_token" "$gh_bin" "$@"
	else
		"$gh_bin" "$@"
	fi
}

run_id="$(printf '%s' "$run_id" | tr -c 'A-Za-z0-9._-' '-')"
run_id="${run_id%-}"
[[ -n "$run_id" ]] || fail "self-test run ID is empty after sanitization"
run_id="${run_id:0:40}"

if [[ -n "$fixtures_clone_url" ]]; then
	clone_url="$fixtures_clone_url"
else
	clone_url="https://github.com/${fixtures_repository}.git"
fi

mkdir -p "$base_dir"
workdir="$(mktemp -d "$base_dir/ci-gates-self-test.XXXXXX")"
cleanup_file="$workdir/cleanup.tsv"
: >"$cleanup_file"
clone=""
askpass=""

cleanup() {
	local status=$?
	local kind ref
	trap - EXIT

	if [[ -n "$clone" && -d "$clone" ]]; then
		# Close pull requests before deleting their head branches.
		while IFS=$'\t' read -r kind ref; do
			[[ "$kind" == "pr" && -n "${ref:-}" ]] || continue
			gh_run api --method PATCH "repos/${fixtures_repository}/pulls/${ref}" -f state=closed >/dev/null 2>&1 ||
				warn "could not close self-test pull request #${ref}"
		done <"$cleanup_file"
		while IFS=$'\t' read -r kind ref; do
			[[ "$kind" == "branch" && -n "${ref:-}" ]] || continue
			"$git_bin" -C "$clone" push --quiet origin --delete "$ref" >/dev/null 2>&1 ||
				warn "could not delete self-test branch ${ref}"
		done <"$cleanup_file"
	fi

	rm -rf "$workdir"
	exit "$status"
}
trap cleanup EXIT

manifest="$workdir/fixtures.json"
if ! gh_run api "repos/${fixtures_repository}/contents/fixtures.json?ref=${fixtures_default_branch}" --jq '.content' |
	tr -d '\n' | base64 -d >"$manifest"; then
	fail "could not read fixtures.json from ${fixtures_repository}@${fixtures_default_branch}"
fi

jq -e '.schema_version == 2 and (.fixtures | type == "array") and (.fixtures | length > 0)' "$manifest" >/dev/null ||
	fail "fixtures.json must be schema version 2 with a non-empty fixtures array"

all_runnable="$(jq -r '.fixtures[] | select(.status == "bootstrap" or .status == "active") | .id' "$manifest")"
[[ -n "$all_runnable" ]] || fail "fixtures.json has no bootstrap or active fixtures to test"

fixture_ids=()
if [[ -n "$fixtures_filter" ]]; then
	IFS=',' read -r -a requested <<<"$fixtures_filter"
	for raw_id in "${requested[@]}"; do
		id="$(printf '%s' "$raw_id" | tr -d '[:space:]')"
		[[ -n "$id" ]] || fail "SELF_TEST_FIXTURES contains an empty fixture ID"
		if ! grep -Fxq "$id" <<<"$all_runnable"; then
			fail "requested fixture '$id' is not runnable (status must be bootstrap or active)"
		fi
		fixture_ids+=("$id")
	done
else
	mapfile -t fixture_ids <<<"$all_runnable"
fi

fixture_value() {
	local id="$1" field="$2"
	jq -r --arg id "$id" --arg field "$field" '.fixtures[] | select(.id == $id) | getpath($field | split("."))' "$manifest"
}

trigger_for() {
	local id="$1" publish has_image
	publish="$(fixture_value "$id" "expected_jobs.publish")"
	has_image="$(fixture_value "$id" "has_image")"

	# A successful publish only exists on a protected tag. Non-container
	# fixtures use pull requests so the PR commit range is exercised. Container
	# fixtures that do not publish use branch dispatch.
	if [[ "$publish" == "success" ]]; then
		printf 'tag\n'
	elif [[ "$id" == "negative-secret" ]]; then
		printf 'pr\n'
	elif [[ "$has_image" == "true" ]]; then
		printf 'dispatch\n'
	else
		printf 'pr\n'
	fi
}

printf 'fixture\ttrigger\tbranch\n'
for id in "${fixture_ids[@]}"; do
	trigger="$(trigger_for "$id")"
	branch="$(fixture_value "$id" "branch")"
	printf '%s\t%s\t%s\n' "$id" "$trigger" "$branch"
done

if [[ "$dry_run" == "true" ]]; then
	note "dry run: manifest selection complete for ${#fixture_ids[@]} fixture(s)"
	exit 0
fi

if [[ "$clone_url" == https://* && -n "$fixtures_token" ]]; then
	askpass="$workdir/git-askpass.sh"
	cat >"$askpass" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
*Username*) printf '%s\n' "x-access-token" ;;
*Password*) printf '%s\n' "${FIXTURES_TOKEN:-}" ;;
*) printf '%s\n' "${FIXTURES_TOKEN:-}" ;;
esac
SH
	chmod 700 "$askpass"
	export GIT_ASKPASS="$askpass"
	export GIT_TERMINAL_PROMPT=0
fi

clone="$workdir/fixtures"
if ! "$git_bin" clone --quiet --no-tags "$clone_url" "$clone"; then
	fail "could not clone ${fixtures_repository}"
fi
"$git_bin" -C "$clone" config user.name "ci-gates-self-test"
"$git_bin" -C "$clone" config user.email "ci-gates-self-test@users.noreply.github.com"

repo_regex="$(printf '%s' "$platform_repository" | sed 's/[][\\.^$*+?(){}|]/\\&/g')"

rewrite_pins() {
	local worktree="$1"
	local workflow_files
	workflow_files="$worktree/.github/workflows"

	if [[ -d "$workflow_files" ]]; then
		find "$workflow_files" -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 |
			xargs -0 -r sed -i -E \
				"s#(${repo_regex}/\.github/workflows/[^@[:space:]]+@)[^[:space:]]+#\1${candidate_sha}#g"
	fi

	[[ -f "$worktree/mise.toml" ]] || fail "fixture branch has no mise.toml"
	sed -i -E \
		"s#(git::https://github\.com/${repo_regex}\.git//mise/ci\.toml\?ref=)[^\"'[:space:]]+#\1${candidate_sha}#g" \
		"$worktree/mise.toml"

	if ! grep -R -Eq "${repo_regex}/\.github/workflows/[^@[:space:]]+@${candidate_sha}" "$workflow_files"; then
		fail "fixture branch does not pin a ${platform_repository} workflow"
	fi
	if ! grep -Eq "git::https://github\.com/${repo_regex}\.git//mise/ci\.toml\?ref=${candidate_sha}" "$worktree/mise.toml"; then
		fail "fixture branch does not pin the ${platform_repository} baseline include"
	fi
}

find_run() {
	local event="$1" sha="$2" attempt response found
	for ((attempt = 1; attempt <= poll_attempts; attempt++)); do
		if ! response="$(gh_run api "repos/${fixtures_repository}/actions/workflows/ci.yml/runs?event=${event}&head_sha=${sha}&per_page=20")"; then
			warn "could not list workflow runs for ${event}@${sha}"
			return 1
		fi
		if ! jq -e 'type == "object" and (.workflow_runs | type == "array")' >/dev/null 2>&1 <<<"$response"; then
			warn "GitHub returned a malformed workflow runs response for ${event}@${sha}"
			return 1
		fi
		if ! found="$(
			jq -r --arg sha "$sha" --arg event "$event" '
				[.workflow_runs[] | select(.head_sha == $sha and .event == $event) | .id][0] // empty
			' <<<"$response"
		)"; then
			warn "could not parse the workflow runs response for ${event}@${sha}"
			return 1
		fi
		if [[ -n "$found" ]]; then
			printf '%s\n' "$found"
			return 0
		fi
		sleep "$poll_interval"
	done
	return 1
}

wait_for_run() {
	local run_id_value="$1" attempt response status
	for ((attempt = 1; attempt <= poll_attempts; attempt++)); do
		if ! response="$(gh_run api "repos/${fixtures_repository}/actions/runs/${run_id_value}")"; then
			warn "could not read workflow run ${run_id_value}"
			return 1
		fi
		if ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$response"; then
			warn "GitHub returned a malformed response for workflow run ${run_id_value}"
			return 1
		fi
		if ! status="$(jq -r '.status // ""' <<<"$response")"; then
			warn "could not parse workflow run ${run_id_value}"
			return 1
		fi
		if [[ "$status" == "completed" ]]; then
			printf '%s\n' "$response"
			return 0
		fi
		sleep "$poll_interval"
	done
	return 1
}

failed=0
summary="${GITHUB_STEP_SUMMARY:-}"
if [[ -n "$summary" ]]; then
	{
		printf '## ci-gates fixture self-test\n\n'
		printf '| Fixture | Trigger | Run | Result |\n'
		printf '|---|---|---|---|\n'
	} >>"$summary"
fi

for id in "${fixture_ids[@]}"; do
	branch="$(fixture_value "$id" "branch")"
	trigger="$(trigger_for "$id")"
	worktree="$workdir/worktree-${id}"
	local_branch="self-test/${id}"
	branch_ref="e2e/${run_id}/${id}"
	tag="${id}-e2e-${run_id}"

	note "testing ${id} (${trigger})"
	if ! "$git_bin" -C "$clone" fetch --quiet origin "$branch"; then
		warn "could not fetch fixture branch ${branch} for ${id}"
		failed=1
		continue
	fi
	if [[ "$trigger" == "pr" ]]; then
		if ! "$git_bin" -C "$clone" fetch --quiet origin "$fixtures_default_branch"; then
			warn "could not fetch metadata branch ${fixtures_default_branch} for ${id}"
			failed=1
			continue
		fi
		# Pull-request runs use the merge commit of head into base. Branching
		# from the canonical fixture branch conflicts with metadata main (both
		# own .github/workflows/ci.yml), which suppresses pull_request runs.
		# Base the ephemeral branch on the latest metadata main, then overlay
		# the fixture root without deleting metadata-only files so concurrent
		# docs updates on main cannot create delete/modify conflicts.
		worktree_base="origin/${fixtures_default_branch}"
	else
		worktree_base="origin/${branch}"
	fi
	if ! "$git_bin" -C "$clone" worktree add --quiet -B "$local_branch" "$worktree" "$worktree_base"; then
		warn "could not create worktree for fixture ${id}"
		failed=1
		continue
	fi
	fixture_sha="$("$git_bin" -C "$clone" rev-parse "origin/${branch}")"

	if ! (
		cd "$worktree"
		if [[ "$trigger" == "pr" ]]; then
			"$git_bin" checkout "$fixture_sha" -- .
		fi
		rewrite_pins "$worktree"
		if [[ "$skip_lock_sync" != "true" && "$id" != "negative-lock" && "$id" != "negative-pin" ]]; then
			if ! ./bin/mise lock --check >/dev/null 2>&1; then
				./bin/mise lock >/dev/null
			fi
		fi
		"$git_bin" add -A
		"$git_bin" commit --quiet --allow-empty -m "test: self-test ${id} ${run_id}"
	); then
		warn "could not prepare self-test commit for ${id}"
		failed=1
		"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
		continue
	fi

	head_sha="$("$git_bin" -C "$worktree" rev-parse HEAD)"
	if ! "$git_bin" -C "$worktree" push --quiet origin "HEAD:refs/heads/${branch_ref}"; then
		warn "could not push ephemeral branch ${branch_ref} for ${id}"
		failed=1
		"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
		continue
	fi
	printf 'branch\t%s\n' "$branch_ref" >>"$cleanup_file"

	run_number=""
	case "$trigger" in
	tag) event="push" ;;
	pr) event="pull_request" ;;
	dispatch) event="workflow_dispatch" ;;
	*)
		warn "unsupported trigger ${trigger} for ${id}"
		failed=1
		"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
		continue
		;;
	esac

	case "$trigger" in
	tag)
		if "$git_bin" -C "$clone" ls-remote --exit-code --tags origin "refs/tags/${tag}" >/dev/null 2>&1; then
			warn "E2E tag ${tag} already exists"
			failed=1
			"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
			continue
		fi
		"$git_bin" -C "$worktree" tag "$tag" "$head_sha"
		if ! "$git_bin" -C "$worktree" push --quiet origin "refs/tags/${tag}"; then
			warn "could not push E2E tag ${tag} for ${id}"
			failed=1
			"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
			continue
		fi
		note "retaining write-once E2E tag ${tag}"
		;;
	pr)
		pr_json="$(gh_run api --method POST "repos/${fixtures_repository}/pulls" \
			-f title="test: self-test ${id} ${run_id}" \
			-f head="$branch_ref" \
			-f base="$fixtures_default_branch" \
			-f body="Ephemeral self-test PR for ${id} at ${candidate_sha}. This PR is closed automatically.")"
		pr_number="$(jq -r '.number // empty' <<<"$pr_json")"
		if [[ -z "$pr_number" ]]; then
			warn "could not create self-test pull request for ${id}"
			failed=1
			"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
			continue
		fi
		printf 'pr\t%s\n' "$pr_number" >>"$cleanup_file"
		;;
	dispatch)
		dispatch_json="$(gh_run api --method POST "repos/${fixtures_repository}/actions/workflows/ci.yml/dispatches" \
			-f ref="$branch_ref" -F return_run_details=true)"
		if [[ -n "$dispatch_json" ]]; then
			run_number="$(jq -r '.workflow_run_id // empty' <<<"$dispatch_json" 2>/dev/null || true)"
		fi
		;;
	esac

	if [[ -z "$run_number" ]]; then
		if ! run_number="$(find_run "$event" "$head_sha")"; then
			warn "could not find the ${event} run for ${id} at ${head_sha}"
			failed=1
			"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
			continue
		fi
	fi

	if ! run_json="$(wait_for_run "$run_number")"; then
		warn "run ${run_number} for ${id} did not complete"
		failed=1
		"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
		continue
	fi
	printf '%s\n' "$run_json" >"$workdir/run.json"

	actual_event="$(jq -r '.event // ""' <<<"$run_json")"
	actual_sha="$(jq -r '.head_sha // ""' <<<"$run_json")"
	if [[ "$actual_event" != "$event" || "$actual_sha" != "$head_sha" ]]; then
		warn "run ${run_number} for ${id} is ${actual_event}@${actual_sha}, expected ${event}@${head_sha}"
		failed=1
		"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
		continue
	fi

	if ! gh_run api "repos/${fixtures_repository}/actions/runs/${run_number}/jobs?per_page=100" >"$workdir/jobs.json" ||
		! gh_run api "repos/${fixtures_repository}/actions/runs/${run_number}/artifacts?per_page=100" >"$workdir/artifacts.json"; then
		warn "could not read jobs or artifacts for ${id} run ${run_number}"
		failed=1
		"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
		continue
	fi

	if bash "$assert_script" "$manifest" "$id" "$workdir/run.json" "$workdir/jobs.json" "$workdir/artifacts.json"; then
		result="pass"
		run_url="$(jq -r '.html_url // ""' <<<"$run_json")"
		note "${id} passed (${run_url})"
	else
		result="fail"
		run_url="$(jq -r '.html_url // ""' <<<"$run_json")"
		warn "${id} failed assertions (${run_url})"
		failed=1
	fi

	if [[ -n "$summary" ]]; then
		# shellcheck disable=SC2016 # literal Markdown backticks in the table.
		printf '| `%s` | `%s` | [%s](%s) | %s |\n' "$id" "$trigger" "$run_number" "$run_url" "$result" >>"$summary"
	fi

	"$git_bin" -C "$clone" worktree remove --force "$worktree" >/dev/null 2>&1 || true
done

if ((failed != 0)); then
	fail "one or more fixture self-tests failed"
fi

note "all ${#fixture_ids[@]} fixture self-test(s) passed"
