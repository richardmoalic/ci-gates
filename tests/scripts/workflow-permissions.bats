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
