#!/usr/bin/env bash
set -euo pipefail
umask 077

version_input="${RELEASE_VERSION:-}"
repository="${RELEASE_REPOSITORY:-}"
commit="${RELEASE_COMMIT:-${GITHUB_SHA:-}}"
ref="${RELEASE_REF:-${GITHUB_REF:-}}"
signing_key="${RELEASE_SIGNING_KEY:-}"
release_token="${RELEASE_TOKEN:-}"
gh_bin="${GH_BIN:-gh}"
git_bin="${GIT_BIN:-git}"
output_dir="${RELEASE_OUTPUT_DIR:-}"
unset RELEASE_SIGNING_KEY RELEASE_TOKEN

fail() {
	printf '::error::release-platform: %s\n' "$*" >&2
	exit 1
}

note() {
	printf 'release-platform: %s\n' "$*"
}

gh_run() {
	GH_TOKEN="$release_token" "$gh_bin" "$@"
}

[[ -n "$version_input" ]] || fail "RELEASE_VERSION is required"
version="${version_input#v}"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] ||
	fail "release version '$version_input' is not valid semver (expected MAJOR.MINOR.PATCH)"
major="${BASH_REMATCH[1]}"
version_tag="v${version}"
major_tag="v${major}"

[[ "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
	fail "RELEASE_REPOSITORY must be an owner/repository slug"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "RELEASE_COMMIT must be a full 40-character Git commit SHA"
[[ "$ref" == "refs/heads/main" ]] ||
	fail "platform releases must run from refs/heads/main (got '${ref:-unset}')"
[[ -n "$release_token" ]] || fail "RELEASE_TOKEN is required"
[[ -n "$signing_key" ]] ||
	fail "PLATFORM_TAG_SIGNING_KEY is not configured; add the SSH signing private key as a repository secret"

command -v "$git_bin" >/dev/null 2>&1 || fail "git is required"
command -v "$gh_bin" >/dev/null 2>&1 || fail "gh is required; run release-platform through mise"
command -v ssh-keygen >/dev/null 2>&1 || fail "ssh-keygen is required for release tag signing"
command -v cog >/dev/null 2>&1 || fail "cog is required; run release-platform through mise"
command -v jq >/dev/null 2>&1 || fail "jq is required; run release-platform through mise"

[[ "$("$git_bin" rev-parse --is-inside-work-tree 2>/dev/null || true)" == "true" ]] ||
	fail "release-platform must run inside a Git worktree"
head_sha="$("$git_bin" rev-parse HEAD)"
[[ "$head_sha" == "$commit" ]] ||
	fail "checked out commit $head_sha does not match RELEASE_COMMIT $commit"
[[ -z "$("$git_bin" status --porcelain --untracked-files=no)" ]] ||
	fail "working tree has tracked changes; release from a clean checkout"

if [[ -z "$output_dir" ]]; then
	output_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-gates-release.XXXXXX")"
fi
mkdir -p "$output_dir"

work_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ci-gates-release-work.XXXXXX")"
key_file="$work_dir/signing-key"
askpass="$work_dir/git-askpass.sh"
allowed_signers="$work_dir/allowed_signers"
cleanup() {
	rm -f "$key_file" "$askpass" "$allowed_signers"
	rm -rf "$work_dir"
}
trap cleanup EXIT

cat >"$askpass" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
*Username*) printf '%s\n' "x-access-token" ;;
*) printf '%s\n' "${RELEASE_TOKEN:-}" ;;
esac
SH
chmod 700 "$askpass"

git_remote() {
	RELEASE_TOKEN="$release_token" GIT_ASKPASS="$askpass" GIT_TERMINAL_PROMPT=0 "$git_bin" "$@"
}

if ! git_remote fetch --quiet --tags origin; then
	fail "could not fetch tags from origin"
fi

if "$git_bin" show-ref --verify --quiet "refs/tags/${version_tag}"; then
	fail "tag ${version_tag} already exists; release tags are immutable"
fi

existing_semver="$("$git_bin" tag --list 'v*' |
	grep -E '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' |
	sort -V | tail -n1 || true)"
if [[ -n "$existing_semver" ]]; then
	newest="$(printf '%s\n%s\n' "$existing_semver" "$version_tag" | sort -V | tail -n1)"
	[[ "$newest" == "$version_tag" ]] ||
		fail "${version_tag} is not newer than existing release ${existing_semver}"
fi

major_exists=false
major_old_ref=""
if "$git_bin" show-ref --verify --quiet "refs/tags/${major_tag}"; then
	major_exists=true
	major_old_ref="$("$git_bin" rev-parse "refs/tags/${major_tag}")"
	major_old_commit="$("$git_bin" rev-parse "refs/tags/${major_tag}^{commit}")"
	if ! "$git_bin" merge-base --is-ancestor "$major_old_commit" "$commit"; then
		fail "refusing to move ${major_tag} backwards: ${major_old_commit} is not an ancestor of ${commit}"
	fi
fi

changelog_file="$output_dir/changelog.md"
cog_stderr="$work_dir/cog.stderr"
cog_ok=true
if [[ -n "$existing_semver" ]]; then
	cog changelog "${existing_semver}..${commit}" >"$changelog_file" 2>"$cog_stderr" || cog_ok=false
else
	cog changelog >"$changelog_file" 2>"$cog_stderr" || cog_ok=false
fi
if [[ -s "$cog_stderr" ]]; then
	invalid_shas="$(grep -E '^Errored commit: [0-9a-f]{40} ' "$cog_stderr" | awk '{print $3}' | sort -u || true)"
	root_shas="$("$git_bin" rev-list --max-parents=0 HEAD)"
	if [[ -z "$invalid_shas" ]]; then
		if [[ "$cog_ok" != "true" ]]; then
			fail "could not generate changelog from Conventional Commits: $(tr '\n' ' ' <"$cog_stderr")"
		fi
	else
		while IFS= read -r sha; do
			[[ -n "$sha" ]] || continue
			if ! grep -Fxq "$sha" <<<"$root_shas"; then
				fail "commit ${sha} is not a Conventional Commit: $(tr '\n' ' ' <"$cog_stderr")"
			fi
		done <<<"$invalid_shas"
		note "ignoring the pre-gate repository root commit in changelog generation"
	fi
elif [[ "$cog_ok" != "true" ]]; then
	fail "could not generate changelog from Conventional Commits"
fi
[[ -s "$changelog_file" ]] || fail "generated changelog is empty"
if [[ "$(head -n1 "$changelog_file")" == "## Unreleased"* ]]; then
	sed -i "1s/^## Unreleased.*/## ${version_tag}/" "$changelog_file"
fi

printf '%s\n' "$signing_key" >"$key_file"
chmod 600 "$key_file"
if ! public_key="$(ssh-keygen -y -f "$key_file" 2>/dev/null)"; then
	fail "RELEASE_SIGNING_KEY is not a valid unencrypted SSH private key"
fi
printf 'ci-gates-release %s\n' "$public_key" >"$allowed_signers"
chmod 600 "$allowed_signers"

tag_config=(
	-c "user.name=${RELEASE_TAGGER_NAME:-ci-gates release}"
	-c "user.email=${RELEASE_TAGGER_EMAIL:-ci-gates-release@users.noreply.github.com}"
	-c "gpg.format=ssh"
	-c "user.signingkey=${key_file}"
)
"$git_bin" "${tag_config[@]}" tag -s -m "ci-gates ${version_tag}" "$version_tag" "$commit"
"$git_bin" "${tag_config[@]}" tag -s -f -m "ci-gates ${major_tag} (moving major tag)" "$major_tag" "$commit"

verify_config=(
	-c "gpg.format=ssh"
	-c "gpg.ssh.allowedSignersFile=${allowed_signers}"
)
"$git_bin" "${verify_config[@]}" tag -v "$version_tag" >/dev/null 2>"$work_dir/verify-version.log" ||
	fail "signed tag ${version_tag} failed verification: $(cat "$work_dir/verify-version.log")"
"$git_bin" "${verify_config[@]}" tag -v "$major_tag" >/dev/null 2>"$work_dir/verify-major.log" ||
	fail "signed tag ${major_tag} failed verification: $(cat "$work_dir/verify-major.log")"

push_refs=("refs/tags/${version_tag}:refs/tags/${version_tag}")
if [[ "$major_exists" == "true" ]]; then
	push_refs+=("+refs/tags/${major_tag}:refs/tags/${major_tag}")
	if ! git_remote push --atomic \
		--force-with-lease="refs/tags/${major_tag}:${major_old_ref}" \
		origin "${push_refs[@]}"; then
		fail "could not push signed release tags ${version_tag} and ${major_tag}"
	fi
else
	push_refs+=("refs/tags/${major_tag}:refs/tags/${major_tag}")
	if ! git_remote push --atomic origin "${push_refs[@]}"; then
		fail "could not push signed release tags ${version_tag} and ${major_tag}"
	fi
fi

if ! release_url="$(gh_run release create "$version_tag" \
	--repo "$repository" \
	--verify-tag \
	--title "$version_tag" \
	--notes-file "$changelog_file")"; then
	fail "tags were pushed, but creating the GitHub release for ${version_tag} failed"
fi

jq -n \
	--arg version "$version" \
	--arg version_tag "$version_tag" \
	--arg major_tag "$major_tag" \
	--arg commit "$commit" \
	--arg repository "$repository" \
	--arg release_url "$release_url" \
	'{
		version: $version,
		version_tag: $version_tag,
		major_tag: $major_tag,
		commit: $commit,
		repository: $repository,
		release_url: $release_url
	}' >"$output_dir/release.json"

{
	printf '### Platform release %s\n\n' "$version_tag"
	printf -- "- Release commit: \`%s\`\n" "$commit"
	printf -- "- Signed immutable tag: \`%s\`\n" "$version_tag"
	printf -- "- Signed moving major tag: \`%s\` -> \`%s\`\n" "$major_tag" "$commit"
	printf -- '- GitHub release: %s\n' "$release_url"
} >"$output_dir/summary.md"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
	cat "$output_dir/summary.md" >>"$GITHUB_STEP_SUMMARY"
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
	{
		printf 'version=%s\n' "$version"
		printf 'version_tag=%s\n' "$version_tag"
		printf 'major_tag=%s\n' "$major_tag"
		printf 'release_url=%s\n' "$release_url"
	} >>"$GITHUB_OUTPUT"
fi

note "released ${version_tag} at ${commit}; ${major_tag} now points to ${commit}"
