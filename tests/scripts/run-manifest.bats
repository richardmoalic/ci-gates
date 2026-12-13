#!/usr/bin/env bats

load 'helpers'

setup() {
    setup_repo
}

@test "writes a deterministic, sorted inventory of active tool versions" {
    make_fake_mise ls '{
      "z-tool": [{"version": "1.2.3", "active": true}],
      "a-tool": [{"version": "0.1.0", "active": true}],
      "inactive": [{"version": "9.9.9", "active": false}]
    }'
    out="$BATS_TEST_TMPDIR/ci-tools.json"

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/run-manifest.sh" "$out"

    [ "$status" -eq 0 ]
    [ -f "$out" ]
    jq -e '.schema_version == 1 and .tools["a-tool"] == "0.1.0" and .tools["z-tool"] == "1.2.3"' "$out"

    run jq -r '.tools | keys_unsorted[]' "$out"
    [ "${lines[0]}" = "a-tool" ]
    [ "${lines[1]}" = "z-tool" ]
}

@test "produces identical output on repeated runs" {
    make_fake_mise ls '{
      "tool": [{"version": "1.0.0", "active": true}]
    }'
    first="$BATS_TEST_TMPDIR/first.json"
    second="$BATS_TEST_TMPDIR/second.json"

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/run-manifest.sh" "$first"
    [ "$status" -eq 0 ]

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/run-manifest.sh" "$second"
    [ "$status" -eq 0 ]

    diff -u "$first" "$second"
}

@test "writes valid JSON to stdout" {
    make_fake_mise ls '{
      "tool": [{"version": "1.0.0", "active": true}]
    }'

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/run-manifest.sh" -

    [ "$status" -eq 0 ]
    printf '%s' "$output" | jq -e '.tools.tool == "1.0.0"'
}

@test "fails without leaving a partial file when mise returns invalid JSON" {
    make_fake_mise ls 'not-json'
    out="$BATS_TEST_TMPDIR/ci-tools.json"

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/run-manifest.sh" "$out"

    [ "$status" -ne 0 ]
    [ ! -e "$out" ]
}

@test "fails when a tool has more than one active version" {
    make_fake_mise ls '{
      "tool": [
        {"version": "1.0.0", "active": true},
        {"version": "2.0.0", "active": true}
      ]
    }'
    out="$BATS_TEST_TMPDIR/ci-tools.json"

    run env MISE_BIN="$REPO/bin/mise" bash "$REPO_ROOT/scripts/run-manifest.sh" "$out"

    [ "$status" -ne 0 ]
    [[ "$output" == *"exactly one active version"* ]]
}
