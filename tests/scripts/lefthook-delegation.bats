#!/usr/bin/env bats

load 'helpers'

@test "every lefthook command delegates to a mise task" {
	cd "$REPO_ROOT"

	run ./bin/mise exec -- yq e -r \
		'[(."pre-commit".commands // {}), (."commit-msg".commands // {})] | .[] | .[] | .run' \
		lefthook.yaml
	[ "$status" -eq 0 ]
	[ -n "$output" ]

	tasks_json="$(./bin/mise tasks --json)"

	while IFS= read -r command; do
		[[ -n "$command" ]] || continue

		if [[ ! "$command" =~ ^\./bin/mise\ run\ ([^ ]+)(\ --\ .*)?$ ]]; then
			printf 'lefthook command does not delegate to mise: %s\n' "$command" >&2
			return 1
		fi

		task="${BASH_REMATCH[1]}"
		if ! printf '%s' "$tasks_json" | jq -e --arg task "$task" 'any(.[]; .name == $task)' >/dev/null; then
			printf 'lefthook references missing mise task: %s\n' "$task" >&2
			return 1
		fi
	done <<<"$output"
}
