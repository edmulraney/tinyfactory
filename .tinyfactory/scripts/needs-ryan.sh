#!/usr/bin/env bash
# Says whether Ryan reviews a pull request, as `reviews=true` or `reviews=false`: not one of Markdown files alone.
# Usage: needs-ryan.sh <base-ref> <head-sha>
#        Run in a checkout that holds the history of both. A diff git cannot list answers `reviews=true`, and the exit is 0.
set -euo pipefail

usage='Usage: needs-ryan.sh <base-ref> <head-sha>'
base="${1:?$usage}"; head="${2:?$usage}"

emit() { echo "$2" >&2; echo "reviews=$1"; exit 0; }

# From git, not GitHub, which lists only some of a large pull request's files. A renamed file counts under both its
# names: a script renamed to Markdown changes code.
files=$(git diff --no-renames --name-only "$base...$head") \
  || emit true "Git could not list the files ${head:0:7} changes from $base, so Ryan reviews it."
[ -n "$files" ] || emit true "Commit ${head:0:7} changes no file from $base, so Ryan reviews it as he would any other."
if changed=$(grep -v -m 1 '\.md$' <<<"$files"); then
  emit true "Commit ${head:0:7} changes more than Markdown files ($changed), so Ryan reviews it."
fi
# Markdown holds no behaviour for Ryan to check (decisions A824).
emit false "Commit ${head:0:7} changes Markdown files alone, so Adam reviews it and Ryan does not."
