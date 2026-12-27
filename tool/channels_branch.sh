#!/usr/bin/env bash
# Reads and writes the `channels` branch, which holds the release manifest
# and nothing else (#827). docs/dev/release-manifest.md describes the file.
#
# Usage:
#   tool/channels_branch.sh checkout <remote> <dir> [<commit>]
#   tool/channels_branch.sh head <dir>
#   tool/channels_branch.sh push <dir> <message>
#
# `checkout` puts the branch in <dir>, a new folder. When the remote has no
# such branch yet, <dir> is an empty repository whose first push creates it,
# with no history in common with master. A remote that can't be read is an
# error and not a first run. With <commit>, it fails unless the branch is still
# at that commit.
#
# `head` prints the commit the branch was at when <dir> was checked out, or
# `none`. It is what a later `checkout` takes as <commit>.
#
# `push` commits v1/channels.json from <dir> and pushes it. It pushes nothing
# when the file hasn't changed. It never forces, so it fails if the branch
# moved since the checkout.
#
# git takes the author, the committer and the credentials from the
# environment, and fails rather than ask for any.
set -euo pipefail

export GIT_TERMINAL_PROMPT=0

branch=channels
manifest=v1/channels.json

usage() {
  echo "Usage: $0 checkout <remote> <dir> [<commit>] | head <dir> | push <dir> <message>" >&2
  exit 64 # EX_USAGE
}

# An unset variable reaches here as "".
for argument in "$@"; do
  [ -n "$argument" ] || usage
done

# The branch's commit in <dir>, or `none`. Fails when <dir> is no checkout.
head_of() {
  local commit
  commit=$(git -C "$1" for-each-ref --format='%(objectname)' "refs/heads/$branch") || return
  echo "${commit:-none}"
}

case "${1-}:$#" in
  checkout:3 | checkout:4)
    remote=$2 dir=$3 expected=${4-}
    # Exits 0 when the branch exists, 2 when the remote has none, and
    # anything else when it couldn't ask.
    found=0
    git ls-remote --exit-code --heads "$remote" "refs/heads/$branch" > /dev/null || found=$?
    case "$found" in
      0)
        git clone --quiet --depth 1 --single-branch --branch "$branch" "$remote" "$dir"
        ;;
      2)
        echo "$remote has no $branch branch yet, so the first push creates it."
        git init --quiet --initial-branch "$branch" "$dir"
        git -C "$dir" remote add origin "$remote"
        ;;
      *)
        echo "Could not look for the $branch branch in $remote." >&2
        exit 1
        ;;
    esac
    if [ -n "$expected" ]; then
      actual=$(head_of "$dir")
      if [ "$actual" != "$expected" ]; then
        echo "The $branch branch has moved: it was at $expected, and is at $actual." >&2
        exit 1
      fi
    fi
    ;;
  head:2)
    head_of "$2"
    ;;
  push:3)
    dir=$2 message=$3
    git -C "$dir" add -- "$manifest"
    if git -C "$dir" diff --cached --quiet; then
      echo "$manifest has not changed, so there is nothing to push."
      exit 0
    fi
    git -C "$dir" commit --quiet --message "$message"
    git -C "$dir" push --quiet origin "HEAD:refs/heads/$branch"
    echo "Pushed $manifest to the $branch branch."
    ;;
  *) usage ;;
esac
