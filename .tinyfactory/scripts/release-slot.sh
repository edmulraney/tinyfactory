#!/usr/bin/env bash
# Gives back the slot of a build whose job ended before the engineer ran, and flags for a person.
# Usage: release-slot.sh <issue-number> [notified]
#        notified  `true` when the ticket already carries a comment saying why it was not built.
#        Needs GH_TOKEN (issues and actions: write; pull requests: read) and GITHUB_REPOSITORY.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"

issue="${1:?Usage: release-slot.sh <issue-number> [notified]}"
notified="${2:-}"

die() { echo "$1" >&2; exit 1; }

# The number goes into calls, so anything that is not one is rejected.
[[ "$issue" =~ ^[0-9]+$ ]] || die "\"$issue\" is not an issue number."

# The label first: a slot given back and not explained costs less than one explained and still held.
gh issue edit "$issue" --remove-label in-progress --add-label needs-human >/dev/null \
  || die "The build of issue #$issue never began, and in-progress could not be taken off it: it holds a slot with no build until the label is removed by hand."

# Only a ticket told why passes its slot to one that waits: an outage or a usage limit would end each next build too.
# No pull request closes, so nothing else starts a waiting ticket: #284 and #293 waited 16 minutes beside a free slot (#297).
if [ "$notified" = true ]; then
  echo "released the slot of issue #$issue, which was told why it was not built"
  "$script_dir/start-waiting.sh" \
    || die "Issue #$issue released its slot, and the tickets that wait with ready were not all started; each is started when a slot next frees."
  exit 0
fi

run_link=""
[ -z "${GITHUB_RUN_ID:-}" ] || run_link=" See $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
# The first line says what a person must do.
gh issue comment "$issue" --body "Add the \`ready\` label again: the build starts when a slot is free.

The build of this ticket never began: its job ended before the engineer started. Nothing was built, and its slot among the tickets in progress was given back.$run_link" >/dev/null \
  || die "The build of issue #$issue never began and its slot was released, but it could not be notified."
echo "released the slot of issue #$issue: its build never began"
