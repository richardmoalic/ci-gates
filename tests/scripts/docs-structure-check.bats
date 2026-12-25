#!/usr/bin/env bats

load 'helpers'

setup() {
    setup_repo
}

# Schema with tight caps so length violations are easy to trigger.
write_schema() {
    write_file "$REPO/docs-structure-schema.yaml" <<'YAML'
version: 1
max_file_length: 60
max_section_length: 30
exclude:
  - ".agent/"
required_sections:
  - id: title
    pattern: "^"
    level: 1
    order: 1
    allow_repeat: false
    message: "Need an H1 title."
  - id: overview
    pattern: "^Overview"
    level: 2
    order: 2
    allow_repeat: false
  - id: scope
    pattern: "^Scope"
    level: 2
    order: 3
    allow_repeat: true
YAML
}

run_check() {
    run bash "$REPO_ROOT/scripts/docs-structure-check.sh" "$REPO"
}

@test "skips when no schema is present (opt-in)" {
    write_file "$REPO/docs/note.md" <<'MD'
# Title
## Overview
some overview text
MD
    add_all

    run_check

    [ "$status" -eq 0 ]
    [[ "$output" == *"docs-structure-check: OK (no schema)"* ]]
}

@test "passes a compliant markdown document" {
    write_schema
    write_file "$REPO/docs/note.md" <<'MD'
# Title
## Overview
some overview text
## Scope
some scope text
MD
    add_all

    run_check

    [ "$status" -eq 0 ]
    [[ "$output" == *"docs-structure-check: OK"* ]]
}

@test "passes a compliant rst document" {
    write_schema
    write_file "$REPO/docs/note.rst" <<'RST'
My Doc
======
Overview
--------
some overview text
Scope
-----
some scope text
RST
    add_all

    run_check

    [ "$status" -eq 0 ]
    [[ "$output" == *"docs-structure-check: OK"* ]]
}

@test "fails when a required section is missing" {
    write_schema
    write_file "$REPO/docs/note.md" <<'MD'
# Title
some text without an overview section
MD
    add_all

    run_check

    [ "$status" -eq 1 ]
    [[ "$output" == *"Missing required section"* ]]
}

@test "fails when the required title is missing entirely" {
    write_schema
    write_file "$REPO/docs/note.md" <<'MD'
just a plain paragraph, no heading
MD
    add_all

    run_check

    [ "$status" -eq 1 ]
    [[ "$output" == *"Missing required section"* ]]
}

@test "fails when a non-repeatable required section is repeated" {
    write_schema
    write_file "$REPO/docs/note.md" <<'MD'
# Title
# Title again
## Overview
overview text
MD
    add_all

    run_check

    [ "$status" -eq 1 ]
    [[ "$output" == *"is repeated but repetition is not allowed"* ]]
}

@test "fails when required sections are out of order" {
    write_schema
    write_file "$REPO/docs/note.md" <<'MD'
# Title
## Scope
scope comes first
## Overview
overview comes second
MD
    add_all

    run_check

    [ "$status" -eq 1 ]
    [[ "$output" == *"out of order"* ]]
}

@test "passes when a repeatable required section is repeated" {
    write_schema
    write_file "$REPO/docs/note.md" <<'MD'
# Title
## Overview
overview text
## Scope
first scope
## Scope
second scope
MD
    add_all

    run_check

    [ "$status" -eq 0 ]
    [[ "$output" == *"docs-structure-check: OK"* ]]
}

@test "fails when the file exceeds max_file_length" {
    write_schema
    mkdir -p "$REPO/docs"
    {
        echo '# Title'
        echo '## Overview'
        seq 1 70 | while read -r i; do echo "line $i"; done
    } > "$REPO/docs/note.md"
    add_all

    run_check

    [ "$status" -eq 1 ]
    [[ "$output" == *"exceeds max_file_length"* ]]
}

@test "fails when a section exceeds max_section_length" {
    write_schema
    mkdir -p "$REPO/docs"
    {
        echo '# Title'
        echo '## Overview'
        seq 1 40 | while read -r i; do echo "overview line $i"; done
        echo '## Scope'
        echo 'scope text'
    } > "$REPO/docs/note.md"
    add_all

    run_check

    [ "$status" -eq 1 ]
    [[ "$output" == *"exceeds max_section_length"* ]]
}

@test "skips documents under excluded prefixes" {
    write_schema
    write_file "$REPO/.agent/notes.md" <<'MD'
plain text with no heading at all
MD
    write_file "$REPO/docs/note.md" <<'MD'
# Title
## Overview
overview text
## Scope
scope text
MD
    add_all

    run_check

    [ "$status" -eq 0 ]
    [[ "$output" == *"docs-structure-check: OK"* ]]
}
