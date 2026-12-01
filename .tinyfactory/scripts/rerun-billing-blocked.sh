#!/usr/bin/env bash
# Reruns, once and oldest first, the jobs GitHub blocked for billing.
# Usage: rerun-billing-blocked.sh   (by flag-idle.yml on its schedule, by start-waiting.yml and merge-group.sh before they start a
#        waiting ticket, and by the driver once jobs start again)
#        Needs GH_TOKEN (actions: write, checks: read) and GH_REPO, or a checkout gh can read.
set -euo pipefail

die() { echo "$1, so nothing was rerun." >&2; exit 1; }
billing_error="The job was not started because recent account payments have failed or your spending limit needs to be increased"

# Each answer is read on a line of its own (decisions H7). GitHub lists the newest run first.
# Runs of the last day, those still in progress among them: with no limit, a call with no billing_error since reran an
# earlier outage's billing errors, already redone by hand (#220).
# jq works the time out: GNU and BSD date disagree on how to ask for a day ago.
since=$(jq -rn 'now - 86400 | todate') || die "The time a day ago could not be worked out"
runs=$(gh api --method GET "repos/{owner}/{repo}/actions/runs" -f "created=>=$since" -f per_page=100 \
  --jq '.workflow_runs[] | "\(.id) \(.conclusion) \(.run_attempt) \(.name): \(.display_title)"') \
  || die "The latest runs could not be listed from GitHub"

found=""
blocked=""
while read -r id conclusion attempt title; do
  [ -n "$id" ] || continue
  if [ "$attempt" = 1 ] && [ "$conclusion" != failure ]; then
    [ "$conclusion" = success ] || continue
  else
    # The first attempt is read: a run already rerun still marks its outage.
    steps=$(gh api "repos/{owner}/{repo}/actions/runs/$id/attempts/1/jobs?per_page=100" --paginate \
      --jq '.jobs[] | "\(.id) \(.conclusion) \(.steps // [] | length) \(.name)"') \
      || die "The jobs of run $id ($title) could not be read from GitHub"
    [ -n "$steps" ] || continue
    was_blocked=""
    for job in $(awk '$2 == "failure" && $3 == 0 { print $1 }' <<<"$steps"); do
      annotations=$(gh api "repos/{owner}/{repo}/check-runs/$job/annotations?per_page=100" --jq '.[].message') \
        || die "What GitHub said of job $job in run $id ($title) could not be read"
      [[ "$annotations" == *"$billing_error"* ]] || continue
      was_blocked=1
      found=1
      # The agent job of a blocked choose-runner ran on the owner's runner, and would run a second time.
      ! grep -qxF "$job failure 0 choose-runner" <<<"$steps" || continue
      # A run already rerun is left, whatever came of it: called while jobs are still blocked, this would otherwise run it
      # again on every call, and a later attempt that failed in a step is a real failure (#220).
      # Prepending to a list read newest first leaves the oldest first.
      # flag-idle, which calls this script, is never rerun beside itself.
      [ "$attempt" != 1 ] || [[ "$title" == "flag-idle: "* ]] || blocked="$id $title"$'\n'"$blocked"
      break
    done
    # A run blocked in part does not end the search: its other jobs began before the billing errors or after them.
    [ -z "$was_blocked" ] || continue
    awk '$3 > 0 { began = 1 } END { exit !began }' <<<"$steps" || continue
  fi
  # A run that started ahead of the billing errors found ends the search: billing errors of an earlier outage were started again by
  # hand as new runs, and running them again would build a ticket twice (#220).
  [ -z "$found" ] || break
done <<<"$runs"

if [ -z "$blocked" ]; then
  echo "No run among the latest 100 of the last day was blocked for billing and not yet rerun: nothing to rerun."
  exit 0
fi

status=0
while read -r id title; do
  [ -n "$id" ] || continue
  # Not retried: a call that failed may still have started the run.
  if gh run rerun "$id" --failed >/dev/null </dev/null; then
    echo "rerunning: $id $title"
  else
    echo "Run $id ($title) was blocked for billing, and GitHub did not rerun it." >&2
    status=1
  fi
done <<<"$blocked"
exit "$status"
