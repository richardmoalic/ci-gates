#!/usr/bin/env bash
set -euo pipefail

if ! command -v gitleaks >/dev/null 2>&1; then
	printf '::error::gitleaks is required; run this task through mise\n' >&2
	exit 1
fi

args=("$@")
scope_set=false
for arg in "$@"; do
	case "$arg" in
	--staged | --log-opts | --log-opts=*) scope_set=true ;;
	esac
done

# A bare gitleaks history scan walks every ref in the clone. That lets a
# deliberate secret on one fixture branch fail unrelated branches in the same
# repository. Scan the checked-out commit's full history unless the caller
# already selected a staged scan or an explicit commit range.
if [[ "$scope_set" == false ]]; then
	args=(--log-opts=HEAD "${args[@]}")
fi

exec gitleaks git --redact --no-banner --verbose --exit-code 1 "${args[@]}"
