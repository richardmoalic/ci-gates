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

@test "consumer verification retains a failure summary artifact" {
	run yq_at_repo_root .github/workflows/consumer-verify.yml \
		'.jobs.verify.steps[] | select(.name == "Record verification failure") | .if'
	[ "$status" -eq 0 ]
	[[ "$output" == *"steps.verify.outcome == 'failure'"* ]]

	run yq_at_repo_root .github/workflows/consumer-verify.yml \
		'.jobs.verify.steps[] | select(.name == "Record verification failure") | .run'
	[ "$status" -eq 0 ]
	[[ "$output" == *"consumer-verify-output/summary.md"* ]]

	run yq_at_repo_root .github/workflows/consumer-verify.yml \
		'.jobs.verify.steps[] | select(.name == "Upload verification artifact") | .with.name'
	[ "$status" -eq 0 ]
	[ "$output" = "consumer-verify-results" ]
}

@test "release workflow is platform-only manual dispatch with minimal write permissions" {
	run yq_at_repo_root .github/workflows/release.yml '.on | keys | sort | join(",")'
	[ "$status" -eq 0 ]
	[ "$output" = "workflow_dispatch" ]

	run yq_at_repo_root .github/workflows/release.yml '.permissions | length'
	[ "$status" -eq 0 ]
	[ "$output" = "0" ]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.release.permissions | keys | sort | join(",")'
	[ "$status" -eq 0 ]
	[ "$output" = "contents" ]

	run yq_at_repo_root .github/workflows/release.yml '.jobs.release.if'
	[ "$status" -eq 0 ]
	[[ "$output" == *"github.ref == 'refs/heads/main'"* ]]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.release.steps[] | select(.name == "Checkout") | .with | [.persist-credentials, .fetch-depth, .fetch-tags] | join(",")'
	[ "$status" -eq 0 ]
	[ "$output" = "false,0,true" ]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.release.steps[] | select(.name == "Create signed platform release") | .env.RELEASE_SIGNING_KEY'
	[ "$status" -eq 0 ]
	[ "$output" = '${{ secrets.PLATFORM_TAG_SIGNING_KEY }}' ]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.release.steps[] | select(.name == "Create signed platform release") | .run'
	[ "$status" -eq 0 ]
	[ "$output" = "./bin/mise exec -- bash scripts/release-platform.sh" ]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.release.outputs.version_tag'
	[ "$status" -eq 0 ]
	[ "$output" = '${{ steps.release.outputs.version_tag }}' ]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.fixture-self-test.permissions | keys | sort | join(",")'
	[ "$status" -eq 0 ]
	[ "$output" = "actions,contents" ]

	run yq_at_repo_root .github/workflows/release.yml \
		'.jobs.fixture-self-test.steps[] | select(.name == "Dispatch fixture self-test on the release tag") | .run'
	[ "$status" -eq 0 ]
	[[ "$output" == *'gh workflow run self-test.yml --repo "$GITHUB_REPOSITORY" --ref "$VERSION_TAG"'* ]]
}
