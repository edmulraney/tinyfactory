#!/usr/bin/env bash
# Decides whether an agent's session, which has just ended, is continued in the same job.
# Usage: continue-session.sh build  <execution-file> <wait-seconds> <role> <issue-number>
#        continue-session.sh fix    <execution-file> <wait-seconds> <role> <pr-number> <head-before> [again]
#        OUTPUT='<json>' continue-session.sh answer <execution-file> <wait-seconds> <role> <pr-number>
#        BUDGET, when set, is the dollars the job's first session was given: a continued session is then given what
#        is left of it as `limit`, the argument `--max-budget-usd <dollars>`.
#        Needs GH_TOKEN (build and fix: to read; contents: write, to save the transcript).
set -euo pipefail

kind="$1"; file="$2"; wait="$3"; role="$4"; number="$5"; before="${6:-}"; retried="${7:-}"
script_dir="$(cd "$(dirname "$0")" && pwd)"
outputs="${GITHUB_OUTPUT:-/dev/null}"

skip() {
  echo "continue=false" >> "$outputs"
  echo "not continued: $1"
  exit "${2:-0}"
}

case "$kind" in
  build)
    key="issue-$number"
    # Open ones only: one closed without merging before a rebuild is not this build's work.
    opened=$(gh pr list --state open --json headRefName,isDraft --jq "[.[] | select(.isDraft | not) | select(.headRefName | test(\"^[a-z]+/$number-\"))] | length") \
      || skip "the pull requests could not be read from GitHub, so it is not known whether one is ready for review" 1
    [ "$opened" -eq 0 ] || skip "a pull request is ready for review for issue #$number"
    labels=$(gh issue view "$number" --json labels --jq '[.labels[].name] | join(" ")') \
      || skip "issue #$number could not be read from GitHub, so it is not known whether the engineer stopped on purpose" 1
    case " $labels " in
      *" needs-human "*) skip "the engineer stopped on purpose and flagged issue #$number" ;;
      *" in-progress "*) ;;
      # As flag-unfinished.sh reads it: only wait-for-ticket.sh leaves ready without in-progress.
      *" ready "*) skip "the engineer stopped on purpose and left issue #$number to wait for the ticket it needs" ;;
    esac
    missing="No pull request is ready for review for issue #$number."
    finish="Do not end your turn until the pull request is marked ready for review, or until you have added the needs-human label and said on the issue why it cannot be, in a comment whose first line is what a person must do, or \"Nothing to do\", then what the factory does next and when."
    ;;
  fix)
    key="pr-$number"
    head=$(gh pr view "$number" --json headRefOid --jq .headRefOid) \
      || skip "pull request #$number could not be read from GitHub, so it is not known whether a fix was pushed" 1
    [ "$head" = "$before" ] || skip "a fix was pushed to pull request #$number"
    missing="Nothing has been pushed to pull request #$number."
    finish="Do not end your turn until the fix is pushed. If nothing needs pushing, because you rebutted every finding or stopped on purpose, and you have said so on the pull request, answer with one line and nothing else: what a person must do now, or \"Nothing to do\", then what the factory does next and when."
    # flag-unfinished.sh puts that line first in its comment.
    ;;
  answer)
    key="pr-$number"
    missing="You have not given your result."
    finish="Do not end your turn until you have given it."
    # A verdict the action did not give is not asked for again.
    OUTPUT=$("$script_dir/review-verdict.sh" "$file"); export OUTPUT
    if [ -n "$OUTPUT" ]; then
      # A verdict post-verdict.sh would refuse is sent back to its reviewer.
      long=$("$script_dir/long-fields.sh")
      [ -n "$long" ] || skip "the agent returned its result"
      missing="Your verdict was refused, because a field holds 40 words at most: $long. Give it again with each such field cut to 40 words or fewer, and nothing else changed."
    fi
    ;;
  *) echo "usage: continue-session.sh build|fix|answer <execution-file> <wait-seconds> <role> <number> [<head-before> [again]]" >&2; exit 2 ;;
esac

ended=""; session=""; cause=""
while IFS='=' read -r name value; do
  case "$name" in ended) ended=$value ;; session) session=$value ;; cause) cause=$value ;; esac
done < <("$script_dir/session-outcome.sh" "$file")

# The turn limit is what bounds a stuck session's cost, so one out of turns is not continued.
case "$ended" in
  none) skip "$cause, so there is no session to continue" ;;
  max_turns) skip "$cause" ;;
  # The usage limit lasts days, so a continued session would meet it again.
  usage_limit) skip "$cause" ;;
  # Spending more than the budget is the owner's decision, so flag-unfinished.sh asks them.
  budget_exhausted) skip "$cause" ;;
esac
[ -n "$session" ] || skip "the result names no session to continue"
if [ "$kind" = fix ] && [ "$retried" = again ] && [ "$ended" = completed ]; then
  skip "the engineer was told nothing had been pushed, and ended the session again without pushing: nothing is taken to need pushing"
fi

# A continued session's limit counts from its own start, and its result carries the whole session's cost.
limit=""
if [ -n "${BUDGET:-}" ]; then
  # A crashed session's result may give 0 for a session that ran turns, so 0 counts only for one that ran none.
  spent=$(jq -r '(if type == "array" then .[-1] else . end)
    | select(.total_cost_usd != 0 or .num_turns == 0) | .total_cost_usd | numbers' "$file" 2>/dev/null) || spent=""
  [ -n "$spent" ] || skip "the result says nothing of what the session spent, so what its pull request's budget has left is not known"
  # Rounded as `ticket-cost.sh --left` rounds the first session's amount, for the reason given there.
  limit=$(awk -v budget="$BUDGET" -v spent="$spent" 'BEGIN { left = int((budget - spent) * 100 + 0.000001) / 100
    printf "--max-budget-usd %.2f\n", (left < 0.01 ? 0.01 : left) }')
fi

# Saved before the wait, so that a job cancelled while it waits has kept the transcript. A review's session is
# given no GitHub token, so the step that posts its verdict saves the copy kept below.
[ "$kind" = answer ] || "$script_dir/save-session.sh" "$role" "$key" "$file"
if [ -n "${RUNNER_TEMP:-}" ]; then
  mkdir -p "$RUNNER_TEMP/cut-short-sessions"
  cp "$file" "$RUNNER_TEMP/cut-short-sessions/$(date -u +%Y%m%dT%H%M%SZ)-$role.json"
fi

if [ "$ended" = api_error ]; then
  echo "waiting $wait seconds before continuing: $cause"
  sleep "$wait"
fi

{
  echo "continue=true"
  echo "session=$session"
  [ -z "$limit" ] || echo "limit=$limit"
  echo "prompt=Your session ended before your work was handed over: $cause. $missing The files and this conversation are as you left them, so carry on from the step you had reached and do not start again. Run every command in the foreground. $finish"
} >> "$outputs"
echo "continuing session $session: $cause"
