#!/usr/bin/env bats

load 'helpers'

setup() {
	setup_repo
	git -C "$REPO" commit --allow-empty -q -m "fixture"
	cd "$REPO"

	mkdir -p .vex
	fake_bin="$(make_fake_scanners)"
	: >"$BATS_TEST_TMPDIR/syft-args"
	: >"$BATS_TEST_TMPDIR/trivy-args"
	: >"$BATS_TEST_TMPDIR/osv-args"
	: >"$BATS_TEST_TMPDIR/docker-args"
	: >"$BATS_TEST_TMPDIR/docker-stdin"
	: >"$BATS_TEST_TMPDIR/github-output"
	: >"$BATS_TEST_TMPDIR/step-summary"

	export SYFT_BIN="$fake_bin/syft"
	export TRIVY_BIN="$fake_bin/trivy"
	export OSV_SCANNER_BIN="$fake_bin/osv-scanner"
	export DOCKER_BIN="$fake_bin/docker"
	export MISE_BIN="$fake_bin/mise"
	export SYFT_ARGS_FILE="$BATS_TEST_TMPDIR/syft-args"
	export TRIVY_ARGS_FILE="$BATS_TEST_TMPDIR/trivy-args"
	export OSV_ARGS_FILE="$BATS_TEST_TMPDIR/osv-args"
	export DOCKER_ARGS_FILE="$BATS_TEST_TMPDIR/docker-args"
	export DOCKER_STDIN_FILE="$BATS_TEST_TMPDIR/docker-stdin"
	export GITHUB_TOKEN=""
	export GITHUB_ACTOR=""
	export GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github-output"
	export GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/step-summary"
	export SCAN_OUTPUT_DIR="$BATS_TEST_TMPDIR/scan-output"
	export HAS_SCAN_TARGET="false"
	export SCAN_SEVERITY="high,critical"
	export SCAN_IGNORE_UNFIXED="true"
	export SCAN_OSV="true"
	export VEX_FILE=".vex/vex.json"
	export VEX_MAX_AGE_DAYS="365"
	export IMAGE_REF=""
	export IMAGE_DIGEST=""
	export TRIVY_HAS_FINDINGS="false"
	export TRIVY_EXIT_CODE=""
	export TRIVY_SCAN_FAIL="false"
	export TRIVY_CONVERT_FAIL="false"
	export SYFT_FAIL="false"
	export OSV_EXIT_CODE="0"
	export OSV_SKIP_OUTPUT="false"
	export MISE_SCAN_TARGET="dist"
}

make_fake_scanners() {
	local dir="$BATS_TEST_TMPDIR/fake-bin"
	mkdir -p "$dir"

	cat >"$dir/syft" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$SYFT_ARGS_FILE"
printf 'cwd=%s\n' "$PWD" >>"$SYFT_ARGS_FILE"
printf 'syft_config=%s\n' "${SYFT_CONFIG:-}" >>"$SYFT_ARGS_FILE"

if [[ "${SYFT_FAIL:-false}" == "true" ]]; then
	exit 1
fi

for arg in "$@"; do
	case "$arg" in
	spdx-json=*)
		printf '%s\n' '{"spdxVersion":"SPDX-2.3","packages":[]}' >"${arg#spdx-json=}"
		;;
	cyclonedx-json=*)
		printf '%s\n' '{"bomFormat":"CycloneDX","components":[]}' >"${arg#cyclonedx-json=}"
		;;
	esac
done
SH
	chmod +x "$dir/syft"

	cat >"$dir/trivy" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$TRIVY_ARGS_FILE"
printf 'cwd=%s\n' "$PWD" >>"$TRIVY_ARGS_FILE"
printf 'trivy_ignore_policy=%s\n' "${TRIVY_IGNORE_POLICY:-}" >>"$TRIVY_ARGS_FILE"

command="${1:-}"
shift || true

output=""
while (($#)); do
	case "$1" in
	--output)
		output="$2"
		shift 2
		;;
	*)
		shift
		;;
	esac
done

if [[ "$command" == "convert" ]]; then
	if [[ "${TRIVY_CONVERT_FAIL:-false}" == "true" ]]; then
		exit 1
	fi
	printf '%s\n' '{"version":"2.1.0","runs":[]}' >"$output"
	exit 0
fi

if [[ "$command" != "image" && "$command" != "fs" && "$command" != "sbom" ]]; then
	echo "unexpected trivy command: $command" >&2
	exit 1
fi

if [[ "${TRIVY_SCAN_FAIL:-false}" == "true" ]]; then
	exit 2
fi

if [[ "${TRIVY_HAS_FINDINGS:-false}" == "true" ]]; then
	cat >"$output" <<'JSON'
{"SchemaVersion":2,"Results":[{"Target":"fixture","Vulnerabilities":[{"VulnerabilityID":"CVE-2026-0001","PkgName":"lodash","InstalledVersion":"4.17.20","FixedVersion":"4.17.21","Severity":"HIGH"}]}]}
JSON
else
	printf '%s\n' '{"SchemaVersion":2,"Results":[]}' >"$output"
fi

if [[ -n "${TRIVY_EXIT_CODE:-}" ]]; then
	exit "$TRIVY_EXIT_CODE"
fi
if [[ "${TRIVY_HAS_FINDINGS:-false}" == "true" ]]; then
	exit 1
fi
SH
	chmod +x "$dir/trivy"

	cat >"$dir/osv-scanner" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$OSV_ARGS_FILE"

output=""
while (($#)); do
	case "$1" in
	--output-file)
		output="$2"
		shift 2
		;;
	*)
		shift
		;;
	esac
done

if [[ "${OSV_SKIP_OUTPUT:-false}" != "true" ]]; then
	printf '%s\n' '{"results":[]}' >"$output"
fi
exit "${OSV_EXIT_CODE:-0}"
SH
	chmod +x "$dir/osv-scanner"

	cat >"$dir/docker" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"$DOCKER_ARGS_FILE"
if [[ "${1:-}" == "login" ]]; then
	cat >"$DOCKER_STDIN_FILE"
fi
SH
	chmod +x "$dir/docker"

	cat >"$dir/mise" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

if [[ -n "${GITHUB_TOKEN:-}" || -n "${GITHUB_ACTOR:-}" ]]; then
	echo "consumer task inherited workflow credentials" >&2
	exit 1
fi
[[ "${1:-}" == "run" ]] || {
	echo "unexpected mise args: $*" >&2
	exit 1
}
printf '%s\n' "${MISE_SCAN_TARGET:-dist}"
SH
	chmod +x "$dir/mise"

	printf '%s' "$dir"
}

write_vex_file() {
	local status="${1:-not_affected}" justification="${2-vulnerable_code_not_in_execute_path}"
	local timestamp="${3:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" action_statement="${4:-}"

	cat >.vex/vex.json <<JSON
{
  "@context": "https://openvex.dev/ns/v0.2.0",
  "@id": "https://example.invalid/vex/fixture",
  "author": "fixture",
  "timestamp": "$timestamp",
  "version": 1,
  "statements": [
    {
      "vulnerability": {"name": "CVE-2026-0001"},
      "products": [{"@id": "pkg:npm/lodash@4.17.20"}],
      "status": "$status",
      "justification": "$justification"${action_statement:+,
      "action_statement": "$action_statement"}
    }
  ]
}
JSON
}

write_vex() {
	write_vex_file "$@"
	git -C "$REPO" add .vex/vex.json
	git -C "$REPO" commit -q -m "add vex"
}

@test "scans the repository, writes dual SBOMs, SARIF, outputs, and summary" {
	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	[[ "$output" == *"scan: OK (No blocking vulnerabilities.)"* ]]
	[ -s "$SCAN_OUTPUT_DIR/sbom.spdx.json" ]
	[ -s "$SCAN_OUTPUT_DIR/sbom.cyclonedx.json" ]
	[ -s "$SCAN_OUTPUT_DIR/trivy.json" ]
	[ -s "$SCAN_OUTPUT_DIR/trivy.sarif" ]
	[ -s "$SCAN_OUTPUT_DIR/summary.md" ]

	grep -Fq -- 'scan --quiet -c' "$SYFT_ARGS_FILE"
	grep -Fq -- "spdx-json=$SCAN_OUTPUT_DIR/sbom.spdx.json" "$SYFT_ARGS_FILE"
	! grep -Fq -- 'registry:' "$SYFT_ARGS_FILE"
	grep -Fq -- 'sbom' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--scanners vuln' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--ignorefile' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--ignore-policy' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--config' "$TRIVY_ARGS_FILE"
	grep -Fq -- 'syft-empty.yaml' "$SYFT_ARGS_FILE"
	grep -Fq -- '--exclude **/.git/**' "$SYFT_ARGS_FILE"
	grep -Fq -- '--exclude **/.ci-gates/**' "$SYFT_ARGS_FILE"
	! grep -Fq -- "cwd=$REPO" "$SYFT_ARGS_FILE"
	! grep -Fq -- "cwd=$REPO" "$TRIVY_ARGS_FILE"
	grep -Fq -- '--severity HIGH,CRITICAL' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--ignore-unfixed' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--exit-code 1' "$TRIVY_ARGS_FILE"
	grep -Fq -- "$SCAN_OUTPUT_DIR/sbom.cyclonedx.json" "$TRIVY_ARGS_FILE"

	grep -qx 'has_scan=true' "$GITHUB_OUTPUT"
	grep -qx 'scan_target=.' "$GITHUB_OUTPUT"
	grep -qx 'scan_artifact=scan-results' "$GITHUB_OUTPUT"
	grep -qx 'sbom_spdx=sbom.spdx.json' "$GITHUB_OUTPUT"
	grep -qx 'sbom_cyclonedx=sbom.cyclonedx.json' "$GITHUB_OUTPUT"
	grep -qx 'trivy_report=trivy.json' "$GITHUB_OUTPUT"
	grep -qx 'has_sarif=true' "$GITHUB_OUTPUT"
	grep -qx 'sarif=trivy.sarif' "$GITHUB_OUTPUT"

	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'Verdict: **PASS**'* ]]
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'No blocking vulnerabilities.'* ]]
}

@test "scans the immutable image digest, not the tag" {
	export IMAGE_REF="ghcr.io/example/app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- "registry:ghcr.io/example/app@$IMAGE_DIGEST" "$SYFT_ARGS_FILE"
	grep -Fq -- 'image --image-src remote' "$TRIVY_ARGS_FILE"
	grep -Fq -- "ghcr.io/example/app@$IMAGE_DIGEST" "$TRIVY_ARGS_FILE"
	grep -qx "scan_target=ghcr.io/example/app@$IMAGE_DIGEST" "$GITHUB_OUTPUT"
	[ ! -s "$DOCKER_ARGS_FILE" ]
}

@test "authenticates image scans to GHCR through stdin" {
	export IMAGE_REF="ghcr.io/example/app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	export GITHUB_TOKEN="fixture-token"
	export GITHUB_ACTOR="fixture-actor"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- 'login ghcr.io --username fixture-actor --password-stdin' "$DOCKER_ARGS_FILE"
	[ "$(cat "$DOCKER_STDIN_FILE")" = "fixture-token" ]
	[[ "$(cat "$DOCKER_ARGS_FILE")" != *"fixture-token"* ]]
}

@test "fails actionably when GHCR authentication needs missing Docker" {
	export IMAGE_REF="ghcr.io/example/app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	export GITHUB_TOKEN="fixture-token"
	export GITHUB_ACTOR="fixture-actor"
	export DOCKER_BIN="$BATS_TEST_TMPDIR/missing-docker"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Docker is required to authenticate GHCR image scans"* ]]
}

@test "rejects a container scan token without an actor" {
	export IMAGE_REF="ghcr.io/example/app"
	export IMAGE_DIGEST="sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	export GITHUB_TOKEN="fixture-token"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"GITHUB_ACTOR is required"* ]]
	[ ! -s "$DOCKER_ARGS_FILE" ]
}

@test "rejects an image target without a digest" {
	export IMAGE_REF="ghcr.io/example/app"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_REF and IMAGE_DIGEST must be provided together"* ]]
}

@test "rejects a non-sha256 image digest" {
	export IMAGE_REF="ghcr.io/example/app"
	export IMAGE_DIGEST="latest"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"IMAGE_DIGEST must be a sha256 digest"* ]]
}

@test "uses the optional ci:scan-target path" {
	mkdir -p dist
	printf 'fixture\n' >dist/app.txt
	export HAS_SCAN_TARGET="true"
	export MISE_SCAN_TARGET="dist"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- "dir:$REPO/dist" "$SYFT_ARGS_FILE"
	grep -Fq -- "$SCAN_OUTPUT_DIR/sbom.cyclonedx.json" "$TRIVY_ARGS_FILE"
	grep -Fq -- 'sbom' "$TRIVY_ARGS_FILE"
	grep -qx 'scan_target=dist' "$GITHUB_OUTPUT"
}

@test "normalizes an explicit root scan target to dot" {
	export HAS_SCAN_TARGET="true"
	export MISE_SCAN_TARGET="."

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- "dir:$REPO" "$SYFT_ARGS_FILE"
	grep -qx 'scan_target=.' "$GITHUB_OUTPUT"
}

@test "does not expose workflow credentials to ci:scan-target" {
	mkdir -p dist
	export HAS_SCAN_TARGET="true"
	export MISE_SCAN_TARGET="dist"
	export GITHUB_TOKEN="fixture-token"
	export GITHUB_ACTOR="fixture-actor"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	[ ! -s "$DOCKER_ARGS_FILE" ]
}

@test "rejects a ci:scan-target path outside the repository" {
	mkdir -p "$BATS_TEST_TMPDIR/outside"
	export HAS_SCAN_TARGET="true"
	export MISE_SCAN_TARGET="../outside"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Scan target must be inside the repository"* ]]
}

@test "rejects a ci:scan-target symlink that escapes the repository" {
	mkdir -p "$BATS_TEST_TMPDIR/outside"
	ln -s "$BATS_TEST_TMPDIR/outside" escape
	export HAS_SCAN_TARGET="true"
	export MISE_SCAN_TARGET="escape"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Scan target must be inside the repository"* ]]
}

@test "rejects multi-line ci:scan-target output" {
	export HAS_SCAN_TARGET="true"
	export MISE_SCAN_TARGET=$'dist\nother'

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"ci:scan-target must print exactly one repository path"* ]]
}

@test "fails the gate on an unexempted blocking vulnerability and retains SARIF" {
	export TRIVY_HAS_FINDINGS="true"
	export TRIVY_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Unexempted blocking vulnerabilities found: HIGH: 1"* ]]
	[ -s "$SCAN_OUTPUT_DIR/trivy.sarif" ]
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'Verdict: **FAIL**'* ]]
	grep -qx 'has_sarif=true' "$GITHUB_OUTPUT"
	grep -qx 'sarif=trivy.sarif' "$GITHUB_OUTPUT"
	[ ! -s "$OSV_ARGS_FILE" ]
}

@test "passes a valid OpenVEX document to Trivy and records the statement" {
	write_vex

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- "--vex $REPO/.vex/vex.json" "$TRIVY_ARGS_FILE"
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'CVE-2026-0001'* ]]
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'not_affected'* ]]
}

@test "rejects an untracked VEX file" {
	write_vex_file

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX_FILE must be committed"* ]]
}

@test "rejects a modified VEX file" {
	write_vex
	printf '\n' >>.vex/vex.json

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX_FILE must match the committed file"* ]]
}

@test "scrubs scanner configuration environment" {
	export SYFT_CONFIG="$BATS_TEST_TMPDIR/syft.yaml"
	export TRIVY_IGNORE_POLICY="$BATS_TEST_TMPDIR/policy.rego"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fxq 'syft_config=' "$SYFT_ARGS_FILE"
	grep -Fxq 'trivy_ignore_policy=' "$TRIVY_ARGS_FILE"
	grep -Fq -- '--ignore-policy' "$TRIVY_ARGS_FILE"
}

@test "treats the ./ default VEX path as optional" {
	export VEX_FILE="./.vex/vex.json"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'VEX: none'* ]]
}

@test "uses a committed custom VEX path" {
	write_vex
	cp .vex/vex.json .vex/custom.json
	git -C "$REPO" add .vex/custom.json
	git -C "$REPO" commit -q -m "add custom vex"
	export VEX_FILE=".vex/custom.json"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	grep -Fq -- "--vex $REPO/.vex/custom.json" "$TRIVY_ARGS_FILE"
}

@test "rejects a missing custom VEX path" {
	export VEX_FILE=".vex/missing.json"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX_FILE does not exist"* ]]
}

@test "rejects a not_affected VEX statement without a justification" {
	write_vex not_affected ""

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"supported OpenVEX justification"* ]]
	[ ! -s "$SYFT_ARGS_FILE" ]
	[ ! -s "$TRIVY_ARGS_FILE" ]
}

@test "rejects an expired VEX document" {
	write_vex not_affected vulnerable_code_not_in_execute_path "2000-01-01T00:00:00Z"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX document expired"* ]]
	[ ! -s "$TRIVY_ARGS_FILE" ]
}

@test "rejects an unsupported VEX justification" {
	write_vex not_affected "because"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"supported OpenVEX justification"* ]]
}

@test "rejects an affected VEX statement without an action statement" {
	write_vex affected

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"require an action_statement"* ]]
}

@test "rejects a VEX document without required OpenVEX fields" {
	write_vex
	jq 'del(."@context")' .vex/vex.json >.vex/vex.tmp
	mv .vex/vex.tmp .vex/vex.json
	git -C "$REPO" add .vex/vex.json
	git -C "$REPO" commit -q -m "remove vex context"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"required document fields"* ]]
}

@test "rejects a future VEX timestamp" {
	write_vex not_affected vulnerable_code_not_in_execute_path "2999-01-01T00:00:00Z"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX timestamp is in the future"* ]]
}

@test "rejects an invalid VEX status" {
	write_vex "definitely_not_valid"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX_FILE has an invalid statement"* ]]
}

@test "rejects an unreasonably large VEX maximum age" {
	write_vex
	export VEX_MAX_AGE_DAYS="999999999999"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX_MAX_AGE_DAYS must be at most 36500"* ]]
}

@test "rejects a VEX document without the UTC timestamp format" {
	write_vex not_affected vulnerable_code_not_in_execute_path "2026-12-01T00:00:00+00:00"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"VEX timestamp must be RFC3339 UTC"* ]]
}

@test "fails actionably when a required scanner is unavailable" {
	export SYFT_BIN="$BATS_TEST_TMPDIR/missing-syft"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"syft is required"* ]]
}

@test "rejects an invalid blocking severity" {
	export SCAN_SEVERITY="high,urgent"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"SCAN_SEVERITY contains an invalid value: URGENT"* ]]
}

@test "does not pass --ignore-unfixed when disabled" {
	export SCAN_IGNORE_UNFIXED="false"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	! grep -Fq -- '--ignore-unfixed' "$TRIVY_ARGS_FILE"
}

@test "keeps a missing OSV report advisory" {
	export OSV_SKIP_OUTPUT="true"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'no report'* ]]
}

@test "keeps a failing OSV advisory scan non-blocking" {
	export OSV_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 0 ]
	[[ "$(cat "$SCAN_OUTPUT_DIR/summary.md")" == *'advisory only'* ]]
	grep -Fq -- 'scan source --recursive' "$OSV_ARGS_FILE"
}

@test "fails actionably when SBOM generation fails" {
	export SYFT_FAIL="true"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"syft failed to generate SPDX and CycloneDX SBOMs"* ]]
	[ ! -s "$TRIVY_ARGS_FILE" ]
}

@test "fails when SARIF conversion fails on a passing gate" {
	export TRIVY_CONVERT_FAIL="true"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"Trivy could not produce the required SARIF report"* ]]
}

@test "fails when Trivy exits nonzero without reporting a finding" {
	export TRIVY_EXIT_CODE="1"

	run bash "$REPO_ROOT/scripts/scan.sh"

	[ "$status" -eq 1 ]
	[[ "$output" == *"trivy exited with code 1 but reported no blocking findings"* ]]
}
