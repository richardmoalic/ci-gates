#!/usr/bin/env bats

load 'helpers'

yq_at_repo_root() {
	local file="$1" expression="$2"
	(cd "$REPO_ROOT" && ./bin/mise exec -- yq e -r "$expression" "$file")
}

@test "non-container entry exposes only source stages" {
	run yq_at_repo_root .github/workflows/pipeline-noncontainer.yml \
		'.jobs | keys | sort | join(",")'

	[ "$status" -eq 0 ]
	[ "$output" = "build,quality,scan,secret-scan" ]
}

@test "non-container entry requests no packages or OIDC permissions" {
	run yq_at_repo_root .github/workflows/pipeline-noncontainer.yml \
		'.jobs[].permissions | keys | .[]'

	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | sort -u | paste -sd, -)" = "actions,contents,security-events" ]
}

@test "non-container scan job requests no packages permission" {
	run yq_at_repo_root .github/workflows/scan-noncontainer.yml \
		'.jobs.scan.permissions | keys | sort | join(",")'

	[ "$status" -eq 0 ]
	[ "$output" = "actions,contents,security-events" ]
}

@test "non-container entry uses the non-container scan stage" {
	run yq_at_repo_root .github/workflows/pipeline-noncontainer.yml \
		'.jobs.scan.uses'

	[ "$status" -eq 0 ]
	[ "$output" = '$/.github/workflows/scan-noncontainer.yml' ]
}

@test "self-test workflow starts from empty permissions and grants only contents read" {
	run yq_at_repo_root .github/workflows/self-test.yml '.permissions | length'
	[ "$status" -eq 0 ]
	[ "$output" = "0" ]

	run yq_at_repo_root .github/workflows/self-test.yml \
		'.jobs.fixtures.permissions | keys | sort | join(",")'
	[ "$status" -eq 0 ]
	[ "$output" = "contents" ]

	! grep -Eq '^[[:space:]]*(packages|id-token):' .github/workflows/self-test.yml
}

@test "self-test workflow skips fork PRs and reports missing dispatch credentials" {
	run yq_at_repo_root .github/workflows/self-test.yml '.jobs.fixtures.if'
	[ "$status" -eq 0 ]
	[[ "$output" == *"github.event.pull_request.head.repo.full_name == github.repository"* ]]

	run yq_at_repo_root .github/workflows/self-test.yml \
		'.jobs.fixtures.steps[] | select(.id == "credentials") | .run'
	[ "$status" -eq 0 ]
	[[ "$output" == *'[ -z "${FIXTURES_TOKEN:-}" ]'* ]]
	[[ "$output" == *"skipping live fixture self-test"* ]]
	[[ "$output" == *"enabled=false"* ]]

	run yq_at_repo_root .github/workflows/self-test.yml \
		'.jobs.fixtures.steps[] | select(.name == "Run live fixture self-test") | .env.FIXTURES_TOKEN'
	[ "$status" -eq 0 ]
	[ "$output" = '${{ secrets.CI_GATES_FIXTURES_TOKEN }}' ]
}
