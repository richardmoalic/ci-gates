#!/usr/bin/env bats

load 'helpers'

setup() {
    setup_repo
}

@test "rejects curl piped to sh" {
    write_file "$REPO/scripts/install.sh" <<'SH'
#!/usr/bin/env bash
curl -fsSL https://example.invalid/install.sh | sh
SH
    add_all

    run bash "$REPO_ROOT/scripts/remote-exec-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Unverified remote execution is not allowed"* ]]
}

@test "rejects wget piped to bash" {
    write_file "$REPO/scripts/install.sh" <<'SH'
#!/usr/bin/env bash
wget -qO- https://example.invalid/install.sh | bash
SH
    add_all

    run bash "$REPO_ROOT/scripts/remote-exec-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Unverified remote execution is not allowed"* ]]
}

@test "rejects shell process substitution from curl" {
    write_file "$REPO/scripts/install.sh" <<'SH'
#!/usr/bin/env bash
bash <(curl -fsSL https://example.invalid/install.sh)
SH
    add_all

    run bash "$REPO_ROOT/scripts/remote-exec-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Unverified remote execution is not allowed"* ]]
}

@test "rejects eval of a downloaded script" {
    write_file "$REPO/scripts/install.sh" <<'SH'
#!/usr/bin/env bash
eval "$(curl -fsSL https://example.invalid/install.sh)"
SH
    add_all

    run bash "$REPO_ROOT/scripts/remote-exec-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Unverified remote execution is not allowed"* ]]
}

@test "allows curl and wget when output is handled explicitly" {
    write_file "$REPO/scripts/install.sh" <<'SH'
#!/usr/bin/env bash
curl -fsSL -o /tmp/tool https://example.invalid/tool
wget -qO /tmp/other https://example.invalid/other
SH
    add_all

    run bash "$REPO_ROOT/scripts/remote-exec-lint.sh" "$REPO"

    [ "$status" -eq 0 ]
    [[ "$output" == *"remote-exec-lint: OK"* ]]
}
