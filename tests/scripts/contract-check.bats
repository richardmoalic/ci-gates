#!/usr/bin/env bats

load 'helpers'

setup() {
    setup_repo
    write_file "$REPO/mise.toml" <<'TOML'
include = ["./mise/ci.toml"]
TOML
    : >"$REPO/mise.lock"
}

setup_contract() {
    make_fake_mise tasks '[{"name":"ci:build"},{"name":"ci:test"},{"name":"ci:lint"}]'
}

@test "accepts the required tasks and reports optional capabilities" {
    setup_contract
    output_file="$BATS_TEST_TMPDIR/github-output"

    run env MISE_BIN="$REPO/bin/mise" GITHUB_OUTPUT="$output_file" \
        bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 0 ]
    [[ "$output" == *"contract-check: OK"* ]]
    grep -qx 'has_lint=true' "$output_file"
    grep -qx 'has_package=false' "$output_file"
    grep -qx 'has_scan_target=false' "$output_file"
}

@test "fails when a required task is missing" {
    make_fake_mise tasks '[{"name":"ci:build"}]'

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Missing required ci:* task(s): ci:test"* ]]
}

@test "fails when mise.lock is missing" {
    setup_contract
    rm "$REPO/mise.lock"

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Missing mise.lock"* ]]
}

@test "fails when the baseline include is missing" {
    setup_contract
    write_file "$REPO/mise.toml" <<'TOML'
[tools]
jq = "1.8.2"
TOML

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"must include the ci-gates baseline"* ]]
}

@test "fails when ci.toml only appears in a comment" {
    setup_contract
    write_file "$REPO/mise.toml" <<'TOML'
# include = ["./mise/ci.toml"]
[tools]
jq = "1.8.2"
TOML

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"must include the ci-gates baseline"* ]]
}

@test "accepts a remote git:: baseline include" {
    setup_contract
    write_file "$REPO/mise.toml" <<'TOML'
include = [
  "git::https://github.com/richardmoalic/ci-gates.git//mise/ci.toml?ref=v1",
]
TOML
    output_file="$BATS_TEST_TMPDIR/github-output"

    run env MISE_BIN="$REPO/bin/mise" GITHUB_OUTPUT="$output_file" \
        bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 0 ]
    [[ "$output" == *"contract-check: OK"* ]]
}

@test "fails when the committed mise wrapper is missing" {
    setup_contract
    rm "$REPO/bin/mise"

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Missing committed mise wrapper"* ]]
}

@test "fails when mise tasks output is not valid JSON" {
    make_fake_mise tasks 'not-json'

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/contract-check.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"did not return a JSON array"* ]]
}
