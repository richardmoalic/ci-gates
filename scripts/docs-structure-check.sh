#!/usr/bin/env bash
# docs-structure-check — schema-driven Markdown/RST section structure validation.
#
# Implements the mdsmith/tiredize "required-structure" rule through a YAML schema:
#   * required sections (id, heading level, text pattern, declaration order, repetition)
#   * max-file-length and max-section-length line caps
#
# Emits GitHub Actions ::error annotations and exits 1 on any violation.
# Prints "docs-structure-check: OK" and exits 0 when no schema is present
# (opt-in) or when every scanned document satisfies the schema.
#
# CI gates own pass/fail; consumers own the schema ("how to write").
#
# Uses only tools from the ci-gates baseline manifest (yq) plus shell text
# utilities, so no new locked tool is required and mise.lock is unchanged.
#
# Usage: docs-structure-check.sh [root] [schema]
#   root    repository root (default: .)
#   schema  path to the YAML schema (default: <root>/docs-structure-schema.yaml)
#
# Schema semantics:
#   max_file_length / max_section_length : caps in lines. A section runs from its
#       heading through the line before the next heading of any level, or end of
#       file. Each heading's direct block is capped independently.
#   required_sections[].level   : required heading level (1 = H1 ... 6 = H6)
#   required_sections[].pattern : extended regex matched against the heading TEXT
#       (leading hashes already stripped). Empty pattern matches any text.
#   required_sections[].order   : declaration sequence (ascending required)
#   required_sections[].allow_repeat : whether the heading may occur more than once
#   exclude : directory prefixes (relative to root) whose documents are skipped

set -euo pipefail

root="${1:-.}"
schema="${2:-${root}/docs-structure-schema.yaml}"

if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    printf '::error::Not a git work tree: %s\n' "$root" >&2
    exit 1
fi
root="$(git -C "$root" rev-parse --show-toplevel)"

case "$schema" in
    /*) ;;
    *)  schema="$root/$schema" ;;
esac

if ! command -v yq >/dev/null 2>&1; then
    printf '::error::yq is required; run this gate through mise\n' >&2
    exit 1
fi

# Opt-in: no schema means the consumer has not adopted docs structure checking.
if [[ ! -f "$schema" ]]; then
    printf '::notice::docs-structure-check: no schema at %s; skipping (opt-in)\n' "$schema" >&2
    printf 'docs-structure-check: OK (no schema)\n'
    exit 0
fi

violations=0

report() {
    local file="$1" line="$2" message="$3"
    file="${file#"$root"/}"
    printf '::error file=%s,line=%s::%s\n' "$file" "$line" "$message" >&2
    violations=$((violations + 1))
}

# --- read schema -----------------------------------------------------------

max_file_length="$(yq e '.max_file_length // 0' "$schema")"
max_section_length="$(yq e '.max_section_length // 0' "$schema")"
section_count="$(yq e '(.required_sections // []) | length' "$schema")"
exclude_count="$(yq e '(.exclude // []) | length' "$schema")"

is_excluded() {
    local rel="$1" i prefix
    for ((i = 0; i < exclude_count; i++)); do
        prefix="$(yq e ".exclude[$i] // \"\"" "$schema")"
        [[ -n "$prefix" ]] || continue
        [[ "$rel" == "$prefix"* ]] && return 0
    done
    return 1
}

# --- heading extraction ----------------------------------------------------

# Markdown ATX headings ("# Title", "## Title", ...).
# Emits: line_number<TAB>level<TAB>heading_text  (leading hashes stripped)
extract_md_headings() {
    local file="$1"
    awk '
    /^#{1,6}[[:space:]]/ {
        hp = $0
        sub(/[^#].*$/, "", hp)
        level = length(hp)
        if (level > 6) level = 6
        text = $0
        sub(/^#{1,6}[[:space:]]*/, "", text)
        sub(/[[:space:]]+$/, "", text)
        printf "%d\t%d\t%s\n", NR, level, text
    }
    ' "$file"
}

# RST adornment headings: a title line followed by an underline of a single
# repeated adornment character at least as long as the title.
# Level is fixed by adornment char: = 1, - 2, ~ 3, ^ 4, " 5, ' 6, other 6.
extract_rst_headings() {
    local file="$1"
    local -a lines=()
    local line prev cur c lvl ok k i n
    i=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        lines+=("$line")
        i=$((i + 1))
    done < "$file"
    n=${#lines[@]}
    for ((i = 1; i < n; i++)); do
        cur="${lines[$i]}"
        prev="${lines[$((i - 1))]}"
        [[ -n "$prev" ]] || continue
        c="${cur:0:1}"
        case "$c" in
            =) ;;
            -) ;;
            ~) ;;
            ^) ;;
            \") ;;
            \') ;;
            *) continue ;;
        esac
        ok=1
        for ((k = 1; k < ${#cur}; k++)); do
            [[ "${cur:$k:1}" == "$c" ]] || { ok=0; break; }
        done
        (( ok )) || continue
        (( ${#cur} >= ${#prev} )) || continue
        case "$c" in
            =) lvl=1 ;;
            -) lvl=2 ;;
            ~) lvl=3 ;;
            ^) lvl=4 ;;
            \") lvl=5 ;;
            \') lvl=6 ;;
            *)  lvl=6 ;;
        esac
        printf '%d\t%d\t%s\n' "$i" "$lvl" "$prev"
    done
}

# --- discover target documents ---------------------------------------------

target_files=()
while IFS= read -r -d '' path; do
    case "$path" in
        *.md | *.rst) target_files+=("$root/$path") ;;
    esac
done < <(git -C "$root" ls-files -z)

# --- process each document -------------------------------------------------

for file in "${target_files[@]+"${target_files[@]}"}"; do
    rel="${file#"$root"/}"
    is_excluded "$rel" && continue

    total_lines="$(wc -l < "$file")"
    total_lines="${total_lines// /}"

    # max-file-length
    if (( max_file_length > 0 )) && (( total_lines > max_file_length )); then
        err_line=$((max_file_length + 1))
        (( err_line > total_lines )) && err_line=$total_lines
        report "$file" "$err_line" \
            "File exceeds max_file_length ($total_lines > $max_file_length lines)."
    fi

    headings_file="$(mktemp)"
    case "$file" in
        *.rst) extract_rst_headings "$file" > "$headings_file" ;;
        *)     extract_md_headings "$file" > "$headings_file" ;;
    esac

    h_lno=(); h_level=(); h_text=()
    while IFS=$'\t' read -r line level text; do
        [[ -n "${line:-}" ]] || continue
        h_lno+=("$line")
        h_level+=("$level")
        h_text+=("$text")
    done < "$headings_file"
    rm -f "$headings_file"

    nh=${#h_lno[@]}

    # max-section-length: lines from a heading to the next heading (any level),
    # or end of file. Each heading's direct block is capped independently.
    if (( max_section_length > 0 )); then
        i=0
        while (( i < nh )); do
            if (( i + 1 < nh )); then
                end=${h_lno[i + 1]}
            else
                end=$((total_lines + 1))
            fi
            span=$((end - h_lno[i]))
            if (( span > max_section_length )); then
                report "$file" "${h_lno[i]}" \
                    "Section exceeds max_section_length ($span > $max_section_length lines): ${h_text[i]}"
            fi
            i=$((i + 1))
        done
    fi

    # required sections: presence + repetition (per spec) and declaration
    # order (walked in document order so out-of-order sections are caught).
    spec_id=(); spec_pattern=(); spec_level=(); spec_order=()
    spec_repeat=(); spec_msg=()
    si=0
    while (( si < section_count )); do
        spec_id+=("$(yq e ".required_sections[$si].id // \"\"" "$schema")")
        spec_pattern+=("$(yq e ".required_sections[$si].pattern // \"\"" "$schema")")
        spec_level+=("$(yq e ".required_sections[$si].level // 0" "$schema")")
        spec_order+=("$(yq e ".required_sections[$si].order // 0" "$schema")")
        spec_repeat+=("$(yq e ".required_sections[$si].allow_repeat // false" "$schema")")
        spec_msg+=("$(yq e ".required_sections[$si].message // \"\"" "$schema")")
        si=$((si + 1))
    done

    # presence and repetition, checked per required section
    si=0
    while (( si < section_count )); do
        count=0
        hi=0
        while (( hi < nh )); do
            if (( h_level[hi] == spec_level[si] )) && [[ "${h_text[hi]}" =~ ${spec_pattern[si]} ]]; then
                count=$((count + 1))
            fi
            hi=$((hi + 1))
        done

        if (( count == 0 )); then
            report "$file" 1 "Missing required section '${spec_id[si]}'.${spec_msg[si]:+ ${spec_msg[si]}}"
        elif (( count > 1 )) && [[ "${spec_repeat[si]}" == "false" ]]; then
            occ=0
            second_lno=0
            hi=0
            while (( hi < nh )); do
                if (( h_level[hi] == spec_level[si] )) && [[ "${h_text[hi]}" =~ ${spec_pattern[si]} ]]; then
                    occ=$((occ + 1))
                    if (( occ == 2 )); then
                        second_lno=${h_lno[hi]}
                        break
                    fi
                fi
                hi=$((hi + 1))
            done
            report "$file" "$second_lno" \
                "Required section '${spec_id[si]}' is repeated but repetition is not allowed.${spec_msg[si]:+ ${spec_msg[si]}}"
        fi
        si=$((si + 1))
    done

    # declaration order: headings in document order must carry non-decreasing
    # required-section order values.
    last_order=0
    hi=0
    while (( hi < nh )); do
        hit=0
        hit_order=0
        si=0
        while (( si < section_count )); do
            if (( h_level[hi] == spec_level[si] )) && [[ "${h_text[hi]}" =~ ${spec_pattern[si]} ]]; then
                hit=1
                hit_order=${spec_order[si]}
                break
            fi
            si=$((si + 1))
        done
        if (( hit )); then
            if (( hit_order < last_order )); then
                report "$file" "${h_lno[hi]}" \
                    "Required section is out of order (expected order >= $last_order, got $hit_order)."
            fi
            last_order=$hit_order
        fi
        hi=$((hi + 1))
    done
done

if (( violations > 0 )); then
    exit 1
fi
printf 'docs-structure-check: OK\n'
