#!/usr/bin/env bash
# Says whether a commit is worth a review, and whether Ryan reviews it, as two lines on stdout.
# Usage: needs-review.sh <base-branch> <head-sha>   (needs GH_TOKEN and GITHUB_REPOSITORY)
#        Prints `review=false` for a build's empty first commit, else `review=true`; then `code=false` when the pull
#        request changes Markdown files alone, which Adam alone reviews (decisions A824), else `code=true`.
set -euo pipefail

base="${1:?Usage: needs-review.sh <base-branch> <head-sha>}"
head="${2:?Usage: needs-review.sh <base-branch> <head-sha>}"

emit() { echo "$3" >&2; echo "review=$1"; echo "code=$2"; exit 0; }

# The commit the run began for, not the branch as it is now: a push may land while the run waits. Asked of GitHub, not
# read from the event's counts, which can be stale. Both reviewers passed such a commit, and the owner was asked to approve it (#228, #265).
# A read that fails starts both reviews, and the exit is still 0: a needless review costs dollars, and a wrongly skipped one leaves the pull request waiting until flag-idle.sh flags it.
# A renamed file counts under both its names: a script renamed to Markdown changes code.
compare=$(gh api "repos/${GITHUB_REPOSITORY:-}/compare/$base...$head" \
    --jq '"\(.ahead_by) \(.files | length) \([.files[]? | .filename, (.previous_filename // empty)] | all(endswith(".md")))"') \
  || emit true true "Could not read from GitHub what commit ${head:0:7} adds to $base, so both reviewers review it."
read -r ahead files markdown <<<"$compare"

if [ "$ahead $files" = "1 0" ]; then
  emit false true "Commit ${head:0:7} is the only one on its branch and changes no file: the build's empty first commit, so no review starts."
fi
# GitHub lists at most 300 of a comparison's files, so a list that long may leave out one that is not Markdown.
if [ "$markdown" = true ] && [[ "$files" =~ ^[0-9]+$ ]] && [ "$files" -gt 0 ] && [ "$files" -lt 300 ]; then
  emit true false "Commit ${head:0:7} changes Markdown files alone, so Adam reviews it and Ryan does not."
fi
emit true true "Commit ${head:0:7} is not a build's empty first commit alone, nor known to change Markdown files alone, so both reviewers review it."
