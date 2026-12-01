#!/usr/bin/env bash
# Prints how many fix rounds a pull request has used, so that everything that needs the count counts it one way.
# Usage: fix-rounds.sh <pr-number> [owner [review-id] | conflict <head|all> | fresh-run <ci.yml-id> | start-checks <head> |
#        review-started <review-id> | conflict-started <head> | runner-rerun]
#        [review-id]  counts only the owner's rounds begun for that "Request changes" review.
#        <head|all>   counts the rounds for a conflict begun at that commit, or at every commit.
#        <head>       after start-checks, counts the times approve-merge.sh started the checks of that commit.
#        <review-id>  after review-started, counts the times missed-reviews.sh acted on that review of the owner's.
#        <head>       after conflict-started, counts the times flag-idle.sh started a round for a conflict at that commit;
#                     the number is then the ticket's, which holds that record.
#        runner-rerun counts the times flag-idle.sh ran a run of the ticket again for its agent job left waiting for the
#                     owner's runner; the number is the ticket's.
#        Needs GH_TOKEN (pull-requests: read).
set -euo pipefail

usage="Usage: fix-rounds.sh <pr-number> [owner [review-id] | conflict <head|all> | fresh-run <ci.yml-id> | start-checks <head> | review-started <review-id> | conflict-started <head> | runner-rerun]"
pr="${1:?$usage}"; whose="${2:-}"; head="${3:-}"
case "$whose" in
  # A round is a comment record-fix-round.sh posted, starting with the marker, which reviews quote.
  "") marker="<!-- factory:fix-round -->" ;;
  # The owner's rounds are not among the three, and their own marker starts the retro.
  owner)
    # The id goes into the filter below, so anything that is not one is refused.
    [[ "$head" =~ ^[0-9]*$ ]] || { echo "$usage" >&2; exit 2; }
    # A record names the review its round was begun for, so the marker without one matches every record.
    marker="<!-- factory:owner-round ${head:+$head }" ;;
  # A round for only a conflict is in neither count above: one at a head refuses another there.
  conflict)
    # The commit goes into the filter below, so anything that is not one is refused.
    [[ "$head" =~ ^([0-9a-f]{7,64}|all)$ ]] || { echo "$usage" >&2; exit 2; }
    # A record names the head its round began with, so the marker without one matches every record.
    marker="<!-- factory:conflict-round "; [ "$head" = all ] || marker+="$head -->" ;;
  # A round only for a ci run with that ci.yml is in no count above: one refuses another.
  fresh-run)
    [[ "$head" =~ ^[0-9a-f]{40,64}$ ]] || { echo "$usage" >&2; exit 2; }
    marker="<!-- factory:fresh-run-round $head -->" ;;
  # A start of the checks is a comment approve-merge.sh posted, which names the commit.
  start-checks)
    [[ "$head" =~ ^[0-9a-f]{40,64}$ ]] || { echo "$usage" >&2; exit 2; }
    marker="<!-- factory:checks-started $head -->" ;;
  # A review GitHub ran nothing for is acted on once, recorded by a comment naming it.
  review-started)
    [[ "$head" =~ ^[0-9]+$ ]] || { echo "$usage" >&2; exit 2; }
    marker="<!-- factory:review-started $head -->" ;;
  # A conflict nothing works on gets one round from flag-idle.sh for a commit, recorded by a comment naming it.
  conflict-started)
    [[ "$head" =~ ^[0-9a-f]{40,64}$ ]] || { echo "$usage" >&2; exit 2; }
    marker="<!-- factory:conflict-started $head -->" ;;
  # A run left waiting for the owner's runner is run again once for a ticket, recorded by a comment on it.
  runner-rerun)
    [ -z "$head" ] || { echo "$usage" >&2; exit 2; }
    marker="<!-- factory:runner-rerun -->" ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
# An id per round and not a length, as gh runs the filter on each page; a failed read is not "no round" (decisions H7).
# The REST list names the account in full: `gh pr view` shortens it to a login a person could hold.
rounds=$(gh api "repos/{owner}/{repo}/issues/$pr/comments?per_page=100" --paginate \
    --jq ".[] | select(.user.login == \"github-actions[bot]\" and ((.body // \"\") | startswith(\"$marker\"))) | .id") \
  || { echo "Could not read the comments of pull request #$pr from GitHub, so its fix rounds are not known." >&2; exit 1; }
grep -c . <<<"$rounds" || true
