#!/usr/bin/env bats

load 'helpers'

setup() {
    setup_repo
}

@test "accepts full-SHA actions, local/self references, reusable workflow tags, and digest-pinned images" {
    write_file "$REPO/.github/workflows/ci.yml" <<'YAML'
jobs:
  build:
    runs-on: ubuntu-24.04
    container:
      image: ghcr.io/example/base@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    services:
      db:
        image: ghcr.io/example/db@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: ./.github/actions/setup
      - uses: $/.github/workflows/quality.yml
      - uses: richardmoalic/ci-gates/.github/workflows/pipeline.yml@v1
YAML
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 0 ]
    [[ "$output" == *"pin-lint: OK"* ]]
}

@test "rejects floating and semver action tags" {
    write_file "$REPO/.github/workflows/ci.yml" <<'YAML'
jobs:
  build:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v4
      - uses: actions/cache@v4.1.0
YAML
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"actions/checkout@v4"* ]]
    [[ "$output" == *"actions/cache@v4.1.0"* ]]
}

@test "accepts digest-pinned Docker actions" {
    write_file "$REPO/.github/workflows/ci.yml" <<'YAML'
jobs:
  build:
    runs-on: ubuntu-24.04
    steps:
      - uses: docker://ghcr.io/example/tool@sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
YAML
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 0 ]
    [[ "$output" == *"pin-lint: OK"* ]]
}

@test "rejects undigested Docker actions" {
    write_file "$REPO/.github/workflows/ci.yml" <<'YAML'
jobs:
  build:
    runs-on: ubuntu-24.04
    steps:
      - uses: docker://ghcr.io/example/tool:v1
YAML
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Docker action 'docker://ghcr.io/example/tool:v1' must be digest-pinned"* ]]
}

@test "rejects branch refs and unpinned reusable workflows" {
    write_file "$REPO/.github/workflows/ci.yml" <<'YAML'
jobs:
  build:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@main
      - uses: richardmoalic/ci-gates/.github/workflows/pipeline.yml@main
YAML
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"actions/checkout@main"* ]]
    [[ "$output" == *"pipeline.yml@main"* ]]
}

@test "rejects undigested container images" {
    write_file "$REPO/.github/workflows/ci.yml" <<'YAML'
jobs:
  build:
    runs-on: ubuntu-24.04
    container:
      image: ubuntu:24.04
    steps:
      - run: echo ok
YAML
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Container image 'ubuntu:24.04' must be digest-pinned"* ]]
}

@test "rejects the latest tag in scripts" {
    write_file "$REPO/scripts/pull.sh" <<'SH'
#!/usr/bin/env bash
docker pull example/app:latest
SH
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Floating ':latest' reference is not allowed"* ]]
}

@test "rejects releases/latest downloads in scripts" {
    write_file "$REPO/scripts/install.sh" <<'SH'
#!/usr/bin/env bash
curl -fsSL https://github.com/example/tool/releases/latest
SH
    add_all

    run bash "$REPO_ROOT/scripts/pin-lint.sh" "$REPO"

    [ "$status" -eq 1 ]
    [[ "$output" == *"Use a pinned release instead of releases/latest"* ]]
}
