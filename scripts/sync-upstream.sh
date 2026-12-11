#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail

branch=ltc_vl7m19k
old_head=$(git rev-parse HEAD)
upstream=$(git rev-parse --verify upstream/main^{commit})
[[ $(git symbolic-ref --short HEAD) == "$branch" ]]
[[ -z $(git status --porcelain) ]]
[[ $(git rev-list --count --merges "$upstream..$old_head") == 0 ]]
if git merge-base --is-ancestor "$upstream" "$old_head"; then
	echo "Already synchronized with $upstream"
	exit 0
fi
before=$(git rev-list --count "$upstream..$old_head")

cleanup() {
	local status=$?
	if (( status != 0 )); then
		git rebase --abort 2>/dev/null || true
		git reset --hard "$old_head" >/dev/null || true
	fi
}
trap cleanup EXIT
export GIT_EDITOR=true

if ! git -c rebase.autoStash=false rebase --no-rebase-merges --empty=drop "$upstream"; then
	while :; do
		git rev-parse --verify REBASE_HEAD >/dev/null
		mapfile -d '' -t conflicts < <(git diff --name-only --diff-filter=U -z)
		if (( ${#conflicts[@]} == 0 )); then
			echo '::error::Rebase stopped without resolvable workflow conflicts.' >&2
			exit 1
		fi
		for path in "${conflicts[@]}"; do
			if [[ $path != .github/workflows/* ]]; then
				echo "::error::Rebase conflict outside workflows: $path" >&2
				exit 1
			fi
		done
		for path in "${conflicts[@]}"; do
			if git cat-file -e "REBASE_HEAD:$path" 2>/dev/null; then
				git restore --source=REBASE_HEAD --staged --worktree -- "$path"
			else
				git rm -f -- "$path"
			fi
		done
		if git diff --cached --quiet; then
			if git rebase --skip; then break; fi
		else
			if git rebase --continue; then break; fi
		fi
	done
fi

# Preserve the fork's exact workflow tree, including upstream additions.
git restore --source="$old_head" --staged --worktree -- .github/workflows
if ! git diff --cached --quiet; then
	[[ $(git rev-list --count "$upstream..HEAD") != 0 ]]
	git commit --amend --no-edit
fi
git diff --exit-code "$old_head" HEAD -- .github/workflows
git merge-base --is-ancestor "$upstream" HEAD
[[ $(git rev-list --count --merges "$upstream..HEAD") == 0 ]]
after=$(git rev-list --count "$upstream..HEAD")
[[ $after -le $before ]]
[[ -z $(git status --porcelain) ]]
git push --force-with-lease="refs/heads/$branch:$old_head" origin "HEAD:refs/heads/$branch"
echo "Synchronized $upstream; local commits: $before -> $after"
