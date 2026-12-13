#!/usr/bin/env bash
set -euo pipefail

if ! command -v gitleaks >/dev/null 2>&1; then
	printf '::error::gitleaks is required; run this task through mise\n' >&2
	exit 1
fi

exec gitleaks git --redact --no-banner --verbose --exit-code 1 "$@"
