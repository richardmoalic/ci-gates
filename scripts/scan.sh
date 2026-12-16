#!/usr/bin/env bash
set -euo pipefail

mise_bin="${MISE_BIN:-./bin/mise}"
syft_bin="${SYFT_BIN:-syft}"
trivy_bin="${TRIVY_BIN:-trivy}"
osv_bin="${OSV_SCANNER_BIN:-osv-scanner}"
docker_bin="${DOCKER_BIN:-docker}"

severity="${SCAN_SEVERITY:-high,critical}"
ignore_unfixed="${SCAN_IGNORE_UNFIXED:-true}"
has_scan_target="${HAS_SCAN_TARGET:-false}"
scan_osv="${SCAN_OSV:-true}"
image_ref="${IMAGE_REF:-}"
image_digest="${IMAGE_DIGEST:-}"
vex_input="${VEX_FILE:-.vex/vex.json}"
vex_max_age_days="${VEX_MAX_AGE_DAYS:-365}"

# A consumer mise.toml can add [env] variables. Remove scanner configuration
# from the environment so the explicit CLI policy is the only configuration.
# Keep the *_BIN overrides and fake-scanner controls used by the unit tests.
scrub_scanner_environment() {
	local var
	while IFS= read -r var; do
		case "$var" in
		SYFT_BIN | TRIVY_BIN | OSV_SCANNER_BIN | DOCKER_BIN | MISE_BIN | JQ_BIN | \
			SYFT_ARGS_FILE | TRIVY_ARGS_FILE | OSV_ARGS_FILE | DOCKER_ARGS_FILE | \
			DOCKER_STDIN_FILE | SYFT_FAIL | TRIVY_FAIL | TRIVY_CONVERT_FAIL | \
			TRIVY_EXIT_CODE | TRIVY_HAS_FINDINGS | TRIVY_SCAN_FAIL | OSV_EXIT_CODE | \
			OSV_SKIP_OUTPUT) ;;
		SYFT_* | TRIVY_* | OSV_SCANNER_*) unset "$var" ;;
		esac
	done < <(compgen -e || true)
}
scrub_scanner_environment

# Capture the workflow token for registry login, then remove it from the
# environment before any consumer task or scanner runs. Credentials reach the
# scanners through a temporary Docker config, never through their environment.
github_token="${GITHUB_TOKEN:-}"
github_actor="${GITHUB_ACTOR:-}"
unset GITHUB_TOKEN GITHUB_ACTOR

github_output="${GITHUB_OUTPUT:-/dev/null}"

fail() {
	printf '::error::%s\n' "$*" >&2
	exit 1
}

warn() {
	printf '::warning::%s\n' "$*" >&2
}

# Validate the VEX age policy even when no VEX document is present, and before
# any arithmetic. At most five digits keeps the multiplication within int64.
if [[ ! "$vex_max_age_days" =~ ^[1-9][0-9]*$ ]]; then
	fail "VEX_MAX_AGE_DAYS must be a positive integer: $vex_max_age_days"
fi
if ((${#vex_max_age_days} > 5)) || ((vex_max_age_days > 36500)); then
	fail "VEX_MAX_AGE_DAYS must be at most 36500 (100 years): $vex_max_age_days"
fi

write_output() {
	printf '%s=%s\n' "$1" "$2" >>"$github_output"
}

require_tool() {
	local bin="$1" label="$2"
	if ! command -v "$bin" >/dev/null 2>&1; then
		fail "$label is required; run scan through mise"
	fi
}

docker_config=""
work_dir=""
cleanup() {
	if [[ -n "$docker_config" ]]; then
		rm -rf "$docker_config"
	fi
	if [[ -n "$work_dir" ]]; then
		rm -rf "$work_dir"
	fi
}
trap cleanup EXIT

setup_registry_auth() {
	local token="$github_token" actor="$github_actor"

	# Public images can be scanned without credentials. The platform passes the
	# token for GHCR because pushed packages may be private.
	if [[ -z "$token" ]]; then
		return 0
	fi
	if [[ -z "$actor" ]]; then
		fail "GITHUB_ACTOR is required when GITHUB_TOKEN is provided for a container scan"
	fi
	if ! command -v "$docker_bin" >/dev/null 2>&1; then
		fail "Docker is required to authenticate GHCR image scans"
	fi
	docker_config="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-docker.XXXXXX")"
	export DOCKER_CONFIG="$docker_config"

	if ! printf '%s' "$token" |
		"$docker_bin" login ghcr.io --username "$actor" --password-stdin >/dev/null 2>&1; then
		fail "Docker login to ghcr.io failed for the scan stage; ensure the workflow grants packages: read"
	fi
}

resolve_repo_path() {
	local candidate="$1" resolved

	if [[ -z "$candidate" ]]; then
		fail "Scan target path is empty"
	fi
	if [[ ! -e "$candidate" ]]; then
		fail "Scan target does not exist: $candidate"
	fi

	if command -v realpath >/dev/null 2>&1; then
		resolved="$(realpath "$candidate")"
	elif command -v readlink >/dev/null 2>&1 &&
		resolved="$(readlink -f "$candidate" 2>/dev/null)" &&
		[[ -n "$resolved" ]]; then
		:
	elif [[ -d "$candidate" ]]; then
		resolved="$(cd "$candidate" && pwd -P)"
	elif [[ -L "$candidate" ]]; then
		fail "Cannot safely resolve scan target symlink: $candidate"
	else
		resolved="$(cd "$(dirname "$candidate")" && pwd -P)/$(basename "$candidate")"
	fi

	case "$resolved" in
	"$root" | "$root"/*) ;;
	*) fail "Scan target must be inside the repository: $candidate" ;;
	esac

	printf '%s' "$resolved"
}

validate_vex() {
	local file="$1" timestamp timestamp_epoch now_epoch max_age_seconds

	if ! jq -e '
		type == "object" and
		(."@context" == "https://openvex.dev/ns/v0.2.0") and
		(."@id" | type == "string" and length > 0) and
		(.author | type == "string" and length > 0) and
		(.version | type == "number" and . >= 1 and floor == .) and
		(.statements | type == "array") and
		(.timestamp | type == "string")
	' "$file" >/dev/null 2>&1; then
		fail "VEX_FILE must be an OpenVEX JSON document with required document fields: ${file#"$root"/}"
	fi

	if ! jq -e '
		all(.statements[];
			(.vulnerability | type == "object") and
			(.vulnerability.name | type == "string" and length > 0) and
			(.products | type == "array" and length > 0) and
			all(.products[];
				((."@id" | type == "string") and (."@id" | length > 0)) and
				(((.subcomponents // []) | type == "array") and
					all((.subcomponents // [])[]; ((."@id" | type == "string") and (."@id" | length > 0))))
			) and
			(.status == "not_affected" or .status == "fixed" or .status == "affected" or .status == "under_investigation")
		)
	' "$file" >/dev/null 2>&1; then
		fail "VEX_FILE has an invalid statement; each statement needs a vulnerability, products, and a supported status: ${file#"$root"/}"
	fi

	if ! jq -e '
		all(.statements[] | select(.status == "not_affected");
			(.justification == "component_not_present" or
			 .justification == "vulnerable_code_not_present" or
			 .justification == "vulnerable_code_not_in_execute_path" or
			 .justification == "vulnerable_code_cannot_be_controlled_by_adversary" or
			 .justification == "inline_mitigations_already_exist"))
	' "$file" >/dev/null 2>&1; then
		fail "VEX_FILE not_affected statements require a supported OpenVEX justification: ${file#"$root"/}"
	fi

	if ! jq -e '
		all(.statements[] | select(.status == "affected");
			(.action_statement | type == "string" and length > 0))
	' "$file" >/dev/null 2>&1; then
		fail "VEX_FILE affected statements require an action_statement: ${file#"$root"/}"
	fi

	timestamp="$(jq -r '.timestamp' "$file")"
	if [[ ! "$timestamp" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
		fail "VEX timestamp must be RFC3339 UTC (YYYY-MM-DDTHH:MM:SSZ): $timestamp"
	fi

	timestamp_epoch="$(jq -r '.timestamp | fromdateiso8601' "$file")" || fail "VEX timestamp is not valid: $timestamp"
	max_age_seconds=$((vex_max_age_days * 86400))
	now_epoch="$(jq -n 'now | floor')"

	if ((timestamp_epoch > now_epoch)); then
		fail "VEX timestamp is in the future: $timestamp"
	fi
	if ((now_epoch - timestamp_epoch > max_age_seconds)); then
		fail "VEX document expired: timestamp $timestamp is older than ${vex_max_age_days} days"
	fi
}

write_summary() {
	local file="$1" counts="$2" verdict="$3" osv_status="$4"

	{
		echo '### Security scan'
		echo
		echo "- Verdict: **${verdict}**"
		echo "- Target: \`${scan_target_label}\`"
		echo "- Blocking severities: \`${severity}\`"
		echo "- Ignore unfixed: \`${ignore_unfixed}\`"
		echo "- SBOM (SPDX): \`sbom.spdx.json\`"
		echo "- SBOM (CycloneDX): \`sbom.cyclonedx.json\`"
		echo "- Vulnerability report: \`trivy.json\`"
		if [[ "$sarif_ok" == "true" ]]; then
			echo "- SARIF: \`trivy.sarif\`"
		else
			echo "- SARIF: unavailable"
		fi
		if [[ -n "$vex_abs" ]]; then
			echo "- VEX: \`${vex_abs#"$root"/}\` (maximum age ${vex_max_age_days} days)"
		else
			echo "- VEX: none"
		fi
		echo "- OSV advisory scan: ${osv_status}"
		echo
		echo '#### Vulnerability summary'
		echo
		printf '%s\n' "$counts"
		if [[ -n "$vex_abs" ]]; then
			echo
			echo '#### VEX statements supplied to Trivy'
			echo
			echo 'Statements validated and supplied to Trivy; only matching findings are exempt.'
			echo
			while IFS=$'\t' read -r cve status justification products; do
				# shellcheck disable=SC2016 # Markdown backticks are literal.
				printf -- '- `%s` — `%s` — %s (%s)\n' "$cve" "$status" "$justification" "$products"
			done < <(jq -r '
				.statements[]
				| select(.status == "not_affected" or .status == "fixed")
				| [
					.vulnerability.name,
					.status,
					(.justification // "no justification"),
					([.products[] | ."@id"] | join(", "))
				]
				| @tsv
			' "$vex_abs")
		fi
	} >"$file"
}

run_osv_advisory() {
	if [[ "$scan_osv" != "true" ]]; then
		printf 'disabled'
		return 0
	fi
	if ! command -v "$osv_bin" >/dev/null 2>&1; then
		printf 'unavailable'
		return 0
	fi

	local args=()
	if [[ "$target_kind" == "image" ]]; then
		args=(scan image --format json --output-file "$osv_json" "$scan_image")
	else
		args=(scan source --recursive --format json --output-file "$osv_json" "$path_target")
	fi

	local osv_rc=0
	set +e
	# Advisory scans must not consume the job timeout if the network hangs.
	timeout 10m "$osv_bin" "${args[@]}" >/dev/null 2>&1
	osv_rc=$?
	set -e

	if [[ ! -s "$osv_json" ]]; then
		printf 'no report (exit %s; advisory only)' "$osv_rc"
		return 0
	fi
	if ((osv_rc == 0)); then
		printf 'report written'
	else
		printf 'report written (exit %s; advisory only)' "$osv_rc"
	fi
}

root="${SCAN_ROOT:-.}"
if [[ ! -d "$root" ]]; then
	fail "Scan root does not exist: $root"
fi
if ! root="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)"; then
	fail "scan.sh must run inside a git work tree"
fi
cd "$root"

case "$ignore_unfixed" in
true | false) ;;
*) fail "SCAN_IGNORE_UNFIXED must be true or false: $ignore_unfixed" ;;
esac
case "$has_scan_target" in
true | false) ;;
*) fail "HAS_SCAN_TARGET must be true or false: $has_scan_target" ;;
esac
case "$scan_osv" in
true | false) ;;
*) fail "SCAN_OSV must be true or false: $scan_osv" ;;
esac

severity="$(printf '%s' "$severity" | tr '[:lower:]' '[:upper:]' | tr -d '[:space:]')"
if [[ -z "$severity" ]]; then
	fail "SCAN_SEVERITY must not be empty"
fi
IFS=',' read -r -a severity_parts <<<"$severity"
for part in "${severity_parts[@]}"; do
	case "$part" in
	UNKNOWN | LOW | MEDIUM | HIGH | CRITICAL) ;;
	*) fail "SCAN_SEVERITY contains an invalid value: $part" ;;
	esac
done

require_tool jq jq
require_tool "$syft_bin" syft
require_tool "$trivy_bin" trivy

if [[ -n "$image_ref" || -n "$image_digest" ]]; then
	if [[ -z "$image_ref" || -z "$image_digest" ]]; then
		fail "IMAGE_REF and IMAGE_DIGEST must be provided together"
	fi
	if [[ ! "$image_ref" =~ ^[a-z0-9][a-z0-9._/-]*$ ]]; then
		fail "IMAGE_REF must be a lowercase image reference without a tag: $image_ref"
	fi
	if [[ ! "$image_digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
		fail "IMAGE_DIGEST must be a sha256 digest: $image_digest"
	fi

	target_kind="image"
	scan_image="${image_ref}@${image_digest}"
	syft_source="registry:${scan_image}"
	trivy_source="$scan_image"
	scan_target_label="$scan_image"
elif [[ "$has_scan_target" == "true" ]]; then
	target_output="$("$mise_bin" run --quiet --output interleave ci:scan-target)" ||
		fail "ci:scan-target failed; fix the consumer task"
	target_output="$(printf '%s' "$target_output" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
	if [[ "$target_output" == *$'\n'* || "$target_output" == *$'\r'* ]]; then
		fail "ci:scan-target must print exactly one repository path"
	fi
	if [[ -z "$target_output" ]]; then
		fail "ci:scan-target printed an empty path"
	fi

	path_target="$(resolve_repo_path "$target_output")"
	target_kind="path"
	if [[ "$path_target" == "$root" ]]; then
		scan_target_label="."
	else
		scan_target_label="${path_target#"$root"/}"
	fi
	if [[ -d "$path_target" ]]; then
		syft_source="dir:$path_target"
	else
		syft_source="file:$path_target"
	fi
else
	path_target="$(resolve_repo_path ".")"
	target_kind="path"
	syft_source="dir:$path_target"
	scan_target_label="."
fi

if [[ -n "${SCAN_OUTPUT_DIR:-}" ]]; then
	mkdir -p "$SCAN_OUTPUT_DIR"
	output_dir="$(cd "$SCAN_OUTPUT_DIR" && pwd -P)"
elif [[ -n "${RUNNER_TEMP:-}" ]]; then
	output_dir="$RUNNER_TEMP/scan-output"
	mkdir -p "$output_dir"
else
	output_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-scan.XXXXXX")"
fi

sbom_spdx="$output_dir/sbom.spdx.json"
sbom_cdx="$output_dir/sbom.cyclonedx.json"
trivy_json="$output_dir/trivy.json"
trivy_sarif="$output_dir/trivy.sarif"
osv_json="$output_dir/osv.json"
summary_file="$output_dir/summary.md"
rm -f "$sbom_spdx" "$sbom_cdx" "$trivy_json" "$trivy_sarif" "$osv_json" "$summary_file"

vex_abs=""
vex_is_default=false
case "$vex_input" in
"" | ".vex/vex.json" | "./.vex/vex.json") vex_is_default=true ;;
esac
if [[ -n "$vex_input" && -e "$vex_input" ]]; then
	vex_abs="$(resolve_repo_path "$vex_input")"
	[[ -f "$vex_abs" ]] || fail "VEX_FILE must point to a file: $vex_input"
	vex_rel="${vex_abs#"$root"/}"
	if ! grep -Fxq -- "$vex_rel" < <(git -C "$root" ls-tree -r --name-only HEAD -- "$vex_rel"); then
		fail "VEX_FILE must be committed to the scanned Git revision: $vex_rel"
	fi
	if ! git -C "$root" diff --quiet HEAD -- "$vex_rel"; then
		fail "VEX_FILE must match the committed file: $vex_rel"
	fi
	validate_vex "$vex_abs"
elif [[ "$vex_is_default" != "true" ]]; then
	fail "VEX_FILE does not exist: $vex_input"
fi

if [[ "$target_kind" == "image" ]]; then
	setup_registry_auth
fi

# Run scanners from outside the consumer workspace with an explicit empty Syft
# config. A consumer .syft.yaml or .trivy.yaml must not exclude components,
# change severity, or load additional ignore rules.
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/ci-gates-scan-work.XXXXXX")"
syft_config="$work_dir/syft-empty.yaml"
: >"$syft_config"
cd "$work_dir"

syft_args=(scan --quiet -c "$syft_config" --output "spdx-json=$sbom_spdx" --output "cyclonedx-json=$sbom_cdx")
if [[ "$target_kind" == "path" ]]; then
	# Syft requires exclusion patterns to start with ./, */, or **/.
	syft_args+=(--exclude '**/.git/**' --exclude '**/.ci-gates/**')
fi
syft_args+=("$syft_source")

if ! "$syft_bin" "${syft_args[@]}"; then
	fail "syft failed to generate SPDX and CycloneDX SBOMs"
fi
if [[ ! -s "$sbom_spdx" ]] || ! jq -e '.spdxVersion | type == "string"' "$sbom_spdx" >/dev/null 2>&1; then
	fail "syft did not produce a valid SPDX JSON SBOM"
fi
if [[ ! -s "$sbom_cdx" ]] || ! jq -e '.bomFormat == "CycloneDX"' "$sbom_cdx" >/dev/null 2>&1; then
	fail "syft did not produce a valid CycloneDX JSON SBOM"
fi

if [[ "$target_kind" == "path" ]]; then
	# Gate the generated SBOM, not a second independent filesystem view, so the
	# tested components are exactly the components recorded in the artifact.
	trivy_source="$sbom_cdx"
	trivy_args=(sbom)
else
	trivy_args=(image --image-src remote)
fi
trivy_args+=(
	--scanners vuln
	--format json
	--output "$trivy_json"
	--severity "$severity"
	--exit-code 1
	--ignorefile ""
	--ignore-policy ""
	--config ""
	--no-progress
	--skip-version-check
	--timeout 10m
)
if [[ "$ignore_unfixed" == "true" ]]; then
	trivy_args+=(--ignore-unfixed)
fi
if [[ -n "$vex_abs" ]]; then
	trivy_args+=(--vex "$vex_abs")
fi
trivy_args+=("$trivy_source")

trivy_rc=0
set +e
"$trivy_bin" "${trivy_args[@]}"
trivy_rc=$?
set -e

if [[ ! -s "$trivy_json" ]]; then
	fail "trivy did not produce a JSON report (exit $trivy_rc)"
fi
if ! jq -e 'type == "object" and .SchemaVersion == 2' "$trivy_json" >/dev/null 2>&1; then
	fail "trivy produced an invalid JSON report"
fi
if ((trivy_rc != 0 && trivy_rc != 1)); then
	fail "trivy scan failed with exit code $trivy_rc"
fi

finding_count="$(jq '[.Results[]?.Vulnerabilities[]?] | length' "$trivy_json")"
if ((trivy_rc == 1 && finding_count == 0)); then
	fail "trivy exited with code 1 but reported no blocking findings; check the scanner output"
fi
counts="$(jq -r '
	[.Results[]?.Vulnerabilities[]? | .Severity] as $severities
	| if ($severities | length) == 0 then "No blocking vulnerabilities."
	  else $severities | group_by(.) | map("\(.[0]): \(length)") | join(", ")
	  end
' "$trivy_json")"

sarif_ok=false
if "$trivy_bin" convert --config "" --ignore-policy "" --format sarif --output "$trivy_sarif" "$trivy_json" >/dev/null 2>&1 &&
	[[ -s "$trivy_sarif" ]] &&
	jq -e '.version == "2.1.0"' "$trivy_sarif" >/dev/null 2>&1; then
	sarif_ok=true
fi

if [[ "$sarif_ok" != "true" ]]; then
	if ((finding_count > 0)); then
		warn "Trivy could not produce SARIF; the JSON report and artifacts are still retained"
	else
		fail "Trivy could not produce the required SARIF report"
	fi
fi

if ((finding_count > 0)); then
	write_summary "$summary_file" "$counts" "FAIL" "skipped after blocking finding"
	write_output has_scan true
	write_output scan_target "$scan_target_label"
	write_output scan_artifact "scan-results"
	write_output sbom_spdx "sbom.spdx.json"
	write_output sbom_cyclonedx "sbom.cyclonedx.json"
	write_output trivy_report "trivy.json"
	write_output has_sarif "$sarif_ok"
	if [[ "$sarif_ok" == "true" ]]; then
		write_output sarif "trivy.sarif"
	else
		write_output sarif ""
	fi
	printf 'scan: FAIL (%s)\n' "$counts" >&2
	printf '::error::Unexempted blocking vulnerabilities found: %s. Review trivy.json and the SARIF artifact.\n' "$counts" >&2
	exit 1
fi

osv_status="$(run_osv_advisory)"
write_summary "$summary_file" "$counts" "PASS" "$osv_status"

write_output has_scan true
write_output scan_target "$scan_target_label"
write_output scan_artifact "scan-results"
write_output sbom_spdx "sbom.spdx.json"
write_output sbom_cyclonedx "sbom.cyclonedx.json"
write_output trivy_report "trivy.json"
write_output has_sarif "$sarif_ok"
if [[ "$sarif_ok" == "true" ]]; then
	write_output sarif "trivy.sarif"
else
	write_output sarif ""
fi

printf 'scan: OK (%s)\n' "$counts"
printf 'scan: wrote %s\n' "$summary_file"
