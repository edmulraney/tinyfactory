#!/usr/bin/env bash
# Flags for a person each ticket in flight that no run is working on and nothing has touched for an hour.
# Usage: flag-idle.sh   (by flag-idle.yml, on its schedule)
#        First it restarts what the Claude usage limit held, once the limit has reset, and then flags nothing.
#        An idle pull request in conflict is given a fix round, once for a commit, before its ticket is flagged.
#        A build, fix round or review that has waited 10 minutes for the owner's runner, with its heartbeat stale, has
#        its run cancelled and run again in full, once for its ticket; a second such wait flags the ticket. A ci run
#        with a newer run of its branch waiting is cancelled and not run again.
#        Needs GH_TOKEN (actions and contents: write; pull-requests: read; issues: write) and GITHUB_REPOSITORY,
#        and AGENT_RUNNER and AGENT_RUNNER_SEEN as agent-runner.sh reads them.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
die() { echo "$1, so nothing was flagged." >&2; exit 1; }

# While the usage limit holds every agent, nothing works on a ticket, and what this run restarts has no run yet.
limit=$("$script_dir/usage-limit.sh" resume) || die "What the Claude usage limit held could not all be started again"
if [ -n "$limit" ]; then
  echo "$limit"
  echo "Nothing was flagged: what the usage limit held is not idle."
  exit 0
fi

# Longer than any gap between two runs of a ticket that is being worked on.
idle_minutes=60

# Each answer is read on a line of its own (decisions H7).
in_flight=$("$script_dir/in-flight.sh") || die "The tickets in flight could not be listed"

# GitHub lists one state a call, and these are all the states of a run that has not ended.
running=""
for state in queued in_progress waiting requested pending; do
  runs=$(gh api --method GET "repos/{owner}/{repo}/actions/runs" -f "status=$state" -f per_page=100 \
    --jq '.workflow_runs[] | "\(.name) \(.head_branch) \(.id) \(.html_url) \(.display_title)"') \
    || die "The runs that are $state could not be read from GitHub"
  running+="$runs"$'\n'
done
# Only a `ci` run names its pull request's branch: a run of the others stands for every ticket.
any=$(awk '$1 == "implement" || $1 == "fix" || $1 == "approve-merge" || $1 == "merge-group" { print $1; exit }' <<<"$running")

status=0
run_link=""
[ -z "${GITHUB_RUN_ID:-}" ] || run_link=" Found by $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"

# GitHub chose an agent job's runner when the job was queued, so one queued for the owner's runner before it stopped,
# or run again alone, waits for it until GitHub cancels it after 24 hours. agent-runner.sh names GitHub's runner once
# the heartbeat is stale or AGENT_RUNNER is gone; while it is fresh, a job waits only for a runner that is busy.
# Longer than a gap in the heartbeat of a machine that is up: runner.sh skips a minute in which GitHub lists none of
# its runners online, as while each registers again after a job.
stranded_minutes=10
stranded=""
if [ "$("$script_dir/agent-runner.sh")" = ubuntu-latest ]; then
  while read -r name branch id url title; do
    # Each run names its ticket: ci by its branch, implement and fix by their run-name. A retro holds no ticket's place,
    # so its job is left to wait. A build's ticket is labelled in-progress only once its job runs.
    case "$name" in implement|fix|ci) ;; *) continue ;; esac
    job=$(gh api "repos/{owner}/{repo}/actions/runs/$id/jobs?per_page=100" \
      --jq '.jobs[] | select(.status == "queued" and (.name | IN("implement", "fix", "review")) and (.labels | index("ubuntu-latest") | not)) | "\(.name) \(.created_at)"') \
      || die "The jobs of run $url could not be read from GitHub"
    [ -n "$job" ] || continue
    queued=${job#* }
    job=${job%% *}
    minutes=$(jq -rn --arg at "$queued" '(now - ($at | fromdateiso8601)) / 60 | floor') \
      || die "How long the $job job of run $url has waited ($queued) could not be worked out"
    [ "$minutes" -ge "$stranded_minutes" ] || continue
    ticket=""
    if [ "$name" = ci ] && [[ "$branch" =~ ^[a-z]+/([0-9]+)- ]]; then
      ticket=${BASH_REMATCH[1]}
    elif [ "$name" = implement ] && [[ "$title" =~ ^implement\ \#([0-9]+)$ ]]; then
      ticket=${BASH_REMATCH[1]}
    elif [ "$name" = fix ] && [[ "$title" =~ ^fix\ \#([0-9]+)$ ]]; then
      ticket=$(awk -v pr="${BASH_REMATCH[1]}" '$1 != "-" && $0 ~ ("pull request #" pr "[;),]") { print $1; exit }' <<<"$in_flight")
    fi
    if [ -z "$ticket" ] || { [ "$name" != implement ] && ! grep -q "^$ticket " <<<"$in_flight"; }; then
      echo "left: run $url waits for the owner's runner, and names no ticket in flight"
      continue
    fi
    waits=$(gh issue view "$ticket" --json labels,updatedAt --jq '[.labels[].name] | index("needs-human") != null') \
      || die "Issue #$ticket could not be read from GitHub"
    if [ "$waits" = true ]; then
      echo "left: run $url waits for the owner's runner, and its ticket #$ticket waits for a person"
      continue
    fi
    reruns=$("$script_dir/fix-rounds.sh" "$ticket" runner-rerun) \
      || die "Whether a run of ticket #$ticket was run again before for the owner's runner could not be read"
    # A push while a ci run waits leaves its newer run pending behind it, in the same concurrency group: cancelling
    # the old run starts the newer one, and running the old one again would check and review a commit replaced.
    newer=""
    [ "$name" != ci ] || newer=$(awk -v branch="$branch" -v id="$id" '$1 == "ci" && $2 == branch && $3 > id { print $4; exit }' <<<"$running")
    stranded+="$ticket $id $reruns $minutes $job $url $newer"$'\n'
  done <<<"$running"
fi

while read -r ticket id reruns minutes job url newer; do
  [ -n "$ticket" ] || continue
  if [ "$reruns" -eq 0 ]; then
    done_by="cancelled run $url and is running it again in full, so that it chooses its runner again"
    [ -z "$newer" ] || done_by="cancelled run $url, so that the newer run $newer of its pull request starts in its place"
    # The record first: a run whose cancel or rerun then fails is left to a person at the next look.
    if ! gh api "repos/{owner}/{repo}/issues/$ticket/comments" -f body="<!-- factory:runner-rerun -->Nothing to do: the factory $done_by.

Its \`$job\` job waited $minutes minutes for the owner's runner, whose heartbeat is stale. A second such wait for this ticket is left for a person.$run_link" >/dev/null; then
      echo "Run $url waits for the owner's runner, and the comment that records running it again could not be posted on ticket #$ticket, so it was left." >&2
      status=1
      continue
    fi
    if ! gh run cancel "$id" >/dev/null; then
      echo "Run $url waits for the owner's runner, and GitHub did not cancel it, so it was not run again." >&2
      status=1
      continue
    fi
    if [ -n "$newer" ]; then
      echo "cancelled: run $url of ticket #$ticket, whose $job job waited $minutes minutes for the owner's runner, so that its newer run $newer starts"
      continue
    fi
    # GitHub runs a run again only once it has ended, and a cancelled job that never started ends in seconds.
    state=""
    for _ in 1 2 3 4 5 6; do
      state=$(gh api "repos/{owner}/{repo}/actions/runs/$id" --jq .status) || state=""
      [ "$state" != completed ] || break
      sleep 10
    done
    if [ "$state" != completed ]; then
      echo "Run $url was cancelled, and GitHub did not say within a minute that it had ended, so it was not run again." >&2
      status=1
      continue
    fi
    # In full, not the agent job alone, which would keep the runner chosen first. Never retried: a start that failed
    # may still have happened.
    if gh run rerun "$id" >/dev/null; then
      echo "running again: run $url of ticket #$ticket, whose $job job waited $minutes minutes for the owner's runner"
    else
      echo "Run $url was cancelled for the owner's runner, and GitHub did not run it again." >&2
      status=1
    fi
    continue
  fi
  if ! gh issue edit "$ticket" --add-label needs-human >/dev/null; then
    echo "Run $url waits for the owner's runner a second time for ticket #$ticket, and needs-human could not be added to it." >&2
    status=1
    continue
  fi
  # The first line says what a person must do.
  if gh issue comment "$ticket" --body "Start \`pnpm runner\` on the owner's machine: run $url waits for it.

Its \`$job\` job has waited $minutes minutes for the owner's runner, whose heartbeat is stale. A run of this ticket waited so once before, and the factory ran that one again in full. GitHub cancels this one 24 hours after it was queued.$run_link" >/dev/null; then
    echo "flagged: #$ticket, whose run $url waits for the owner's runner a second time"
  else
    echo "Ticket #$ticket was flagged needs-human, with run $url waiting for the owner's runner, but it could not be told why." >&2
    status=1
  fi
done <<<"$stranded"

if [ -z "$in_flight" ]; then
  echo "Nothing is in flight: nothing to flag."
  exit "$status"
fi

# All is read before anything is flagged, so a failed read leaves no ticket flagged and another not.
to_flag=""
while IFS= read -r line; do
  ticket=${line%% *}
  what=${line#* }
  if [ "$ticket" = - ]; then
    echo "left: $what"
    continue
  fi
  # A ticket that waits with ready for a place is started by start-waiting.sh.
  if [[ "$what" == "#$ticket (waiting with ready; "* ]]; then
    echo "left: #$ticket waits with ready for a place"
    continue
  fi
  about=${what#*(}
  about=${about%)}
  if [[ "$what" == *"waiting for a person"* ]]; then
    echo "left: #$ticket waits for a person"
    continue
  fi
  issue=$(gh issue view "$ticket" --json labels,updatedAt \
    --jq '"\([.labels[].name] | index("needs-human") != null) \(.updatedAt)"') \
    || die "Issue #$ticket could not be read from GitHub"
  if [ "${issue%% *}" = true ]; then
    echo "left: #$ticket waits for a person"
    continue
  fi
  touched=${issue#* }
  run=$any
  ready=""
  conflict=""
  for pr in $(grep -oE 'pull request #[0-9]+' <<<"$about" | grep -oE '[0-9]+' || true); do
    pull=$(gh pr view "$pr" --json updatedAt,headRefName,headRefOid,mergeable,isDraft \
      --jq '"\(.updatedAt) \(.mergeable) \(.isDraft) \(.headRefOid) \(.headRefName)"') \
      || die "Pull request #$pr of ticket #$ticket could not be read from GitHub"
    read -r at mergeable draft head branch <<<"$pull"
    [[ "$at" < "$touched" ]] || touched=$at
    [ "$draft" != false ] || ready=$pr
    [ "$mergeable" != CONFLICTING ] || [ "$draft" != false ] || conflict="$pr $head"
    [ -n "$run" ] || run=$(awk -v branch="$branch" '$1 == "ci" && $2 == branch { print $1; exit }' <<<"$running")
  done
  if [ -n "$run" ]; then
    echo "left: #$ticket has a run going or queued ($run)"
    continue
  fi
  minutes=$(jq -rn --arg at "$touched" '(now - ($at | fromdateiso8601)) / 60 | floor') \
    || die "When ticket #$ticket was last touched ($touched) could not be worked out"
  if [ "$minutes" -lt "$idle_minutes" ]; then
    echo "left: #$ticket was touched $minutes minutes ago"
    continue
  fi
  # start: the pull request and commit a fix round is started for, in place of a flag, or `-`.
  start=-
  if [ -n "$conflict" ]; then
    pr=${conflict% *}
    # The factory starts the round for a commit once, and a person is asked only after it.
    started=$("$script_dir/fix-rounds.sh" "$ticket" conflict-started "${conflict#* }") \
      || die "Whether a fix round was started before for the conflict of pull request #$pr could not be read"
    if [ "$started" -eq 0 ]; then
      page=$("$script_dir/workflow-page.sh" fix.yml pr="$pr") || die "The page that starts a fix round for pull request #$pr could not be named"
      start=$conflict
      todo="Start a fix round on $page: it fits the branch to \`main\`."
      next="Pull request #$pr conflicts with \`main\`, and GitHub did not start the fix round the factory asked for."
    else
      todo="Submit a \"Request changes\" review on pull request #$pr saying how to fit it to \`main\`: that starts a fix round that is not one of the three."
      next="Pull request #$pr conflicts with \`main\`, and the fix round the factory started for this commit left it so."
    fi
  elif [ -n "$ready" ]; then
    todo="Open the checks of pull request #$ready and run again the job they show stopped: the pull request merges once its checks and reviews pass."
    next="Pull request #$ready is ready for review, and no check, review, fix round or merge is going for it."
  else
    todo="Add the \`ready\` label again: a build starts when a place is free."
    next="No build of it is going."
  fi
  to_flag+="$ticket $minutes $touched $about"$'\t'"$next"$'\t'"$todo"$'\t'"$start"$'\n'
done <<<"$in_flight"

if [ -z "$to_flag" ]; then
  echo "Every ticket in flight has a run going or queued, waits for a person, or was touched in the last $idle_minutes minutes: nothing to flag."
  exit "$status"
fi

flagged=""
while IFS=$'\t' read -r found next todo start; do
  [ -n "$found" ] || continue
  read -r ticket minutes touched about <<<"$found"
  if [ "$start" != - ]; then
    pr=${start% *}
    # The record first, so that a start GitHub refuses is not retried at the next run, and on the ticket,
    # where this token may write.
    if ! gh api "repos/{owner}/{repo}/issues/$ticket/comments" -f body="<!-- factory:conflict-started ${start#* } -->Nothing to do: the factory is starting a fix round of pull request #$pr, which fits its branch to \`main\`.

Pull request #$pr conflicts with \`main\`, and nothing had happened on this ticket for $minutes minutes.$run_link" >/dev/null; then
      echo "Pull request #$pr conflicts with main, and the comment that records its fix round's start could not be posted, so none was started." >&2
      status=1
      continue
    fi
    # Never retried: a start that failed may still have happened.
    if gh workflow run fix.yml -f pr="$pr" >/dev/null; then
      echo "started: a fix round for pull request #$pr of ticket #$ticket, which conflicts with main"
      continue
    fi
  fi
  # The label first: it keeps the next run from flagging the ticket again.
  if ! gh issue edit "$ticket" --add-label needs-human --remove-label in-progress >/dev/null; then
    echo "Nothing is working on ticket #$ticket, and needs-human could not be added to it: it was not flagged." >&2
    status=1
    continue
  fi
  flagged=yes
  # The first line says what a person must do.
  if gh issue comment "$ticket" --body "$todo

Nothing is working on this ticket. It is in flight ($about), no run is going or queued for it, and nothing has happened on it since $touched, $minutes minutes ago. $next$run_link" >/dev/null; then
    echo "flagged: #$ticket ($about), last touched $minutes minutes ago"
  else
    echo "Ticket #$ticket was flagged needs-human, with nothing working on it, but it could not be told why." >&2
    status=1
  fi
done <<<"$to_flag"
# A ticket flagged with no pull request gave its place back, and it goes to a ticket that waits.
if [ -n "$flagged" ] && ! "$script_dir/start-waiting.sh"; then
  echo "Tickets were flagged, and the tickets that wait with ready were not all started; each is started when a place next frees." >&2
  status=1
fi
exit "$status"
