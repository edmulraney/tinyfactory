#!/usr/bin/env bash
# Tests that no workflow takes a conversation of the factory console for a ticket: only its closing starts a job.
. "$(dirname "$0")/helpers.sh"

workflows="$root/.tinyfactory/workflows"
jobs_of() { sed -n '/^jobs:$/,$p' "$workflows/$1.yml" | sed -n 's/^  \([a-z0-9-]*\):$/\1/p'; }
job() { awk -v job="  $2:" '$0 == job { on = 1; next } /^  [a-z0-9-]+:$/ { on = 0 } on' "$workflows/$1.yml"; }
condition() { job "$1" "$2" | awk '/^    if:/ { on = 1; print; next } on && /^      / { print; next } { on = 0 }' | sed 's/^ *//; s/^if: *//; s/^>- *//' | paste -sd' ' -; }

# swap <old> <new>: replaces every <old> in $found with <new>, as written.
swap() {
  local rest="$found" out=""
  while [[ "$rest" == *"$1"* ]]; do
    out+="${rest%%"$1"*}$2"
    rest=${rest#*"$1"}
  done
  found="$out$rest"
}

# runs <workflow> <job> <event> <labels> [label added] [comment]: whether the job's condition, as the workflow holds it,
# lets it run for that event on an issue the owner opened with those labels, in a private repository with the owner's
# runner set. Each part of a condition is replaced by its value, so a part this test does not know fails it.
runs() {
  local yes="'yes'" no="''" label value
  found=$(condition "$1" "$2")
  found=${found#'${{ '}
  found=${found%' }}'}
  while [[ "$found" =~ contains\(github\.event\.issue\.labels\.\*\.name,\ \'([a-z-]+)\'\) ]]; do
    label=${BASH_REMATCH[1]}
    value=$no
    if tr ' ' '\n' <<<"$4" | grep -qxF "$label"; then value=$yes; fi
    swap "${BASH_REMATCH[0]}" "$value"
  done
  local owners="contains(fromJSON('[\"OWNER\",\"MEMBER\",\"COLLABORATOR\"]'), github.event.issue.author_association"
  local bots="contains(fromJSON('[\"claude[bot]\",\"github-actions[bot]\"]'), github.event.issue.user.login"
  swap "$owners || github.event.pull_request.author_association)" "$yes"
  swap "$owners)" "$yes"
  swap "$bots || github.event.pull_request.user.login)" "$no"
  swap "$bots)" "$no"
  value=$no
  [[ "${6:-}" != *@claude* ]] || value=$yes
  swap "contains(github.event.comment.body, '@claude')" "$value"
  swap '!cancelled()' "$yes"
  swap github.event.repository.private "$yes"
  swap vars.AGENT_RUNNER "'agent-runner'"
  swap github.event_name "'$3'"
  swap github.event.label.name "'${5:-}'"
  swap github.event.issue.pull_request "$no"
  swap github.event.comment.user.login "'owner'"
  swap github.event.sender.login "'owner'"
  swap github.repository_owner "'owner'"
  swap "!'" "! '"
  [[ ! "$found" =~ (github\.|contains|fromJSON|vars\.|\(\)) ]] || fail "the condition of the $2 job of $1 holds a part this test does not know: $found"
  eval "[[ $found ]]"
}

# Each workflow an event on an issue starts: a new one must say here what it does with a conversation.
on_issues=$(grep -lE '^  (issues|issue_comment):' "$workflows"/*.yml | xargs -n1 basename | sed 's/\.yml$//' | xargs)

scenario "the workflows an issue's events start are the seven this test knows"
[ "$on_issues" = "claude close-idea implement record-conversation refine retro revert" ] \
  || fail "expected the seven workflows, got: $on_issues. Add a new one here, with what an event on a conversation does in it"

scenario "the conditions are read as GitHub reads them: a ticket's events start the jobs a conversation's do not"
runs claude claude issue_comment "" "" "@claude start #12" || fail "expected the owner's @claude on a ticket to start claude"
runs implement implement issues "ready" ready || fail "expected ready on a ticket to start its build"
runs refine refine issue_comment "idea" "" "Go, in one slice." || fail "expected the owner's comment on an idea to start Peta"
runs close-idea close issues "tweak" || fail "expected a closed ticket to start close-idea"
! runs record-conversation record issues "tweak" || fail "expected a closed ticket to record no conversation"

scenario "opening a conversation, which labels it, starts no job"
for workflow in $on_issues; do
  grep -qE '^  issues:' "$workflows/$workflow.yml" && grep -A1 -E '^  issues:' "$workflows/$workflow.yml" | grep -q labeled || continue
  for job in $(jobs_of "$workflow"); do
    ! runs "$workflow" "$job" issues "console" console || fail "expected the console label on a new conversation not to start the $job job of $workflow"
  done
done

scenario "the owner's message in a conversation starts neither claude nor refine, even when it holds @claude"
for job in $(jobs_of claude); do
  ! runs claude "$job" issue_comment "console" "" "@claude what waits for me?" || fail "expected no $job job of claude"
done
for job in $(jobs_of refine); do
  ! runs refine "$job" issue_comment "console" "" "@claude what waits for me?" || fail "expected no $job job of refine"
  ! runs refine "$job" issue_comment "console" "" "What waits for me?" || fail "expected no $job job of refine"
done

scenario "ending a conversation, which closes it, records it and starts nothing else"
runs record-conversation record issues "console" || fail "expected a closed conversation to be recorded"
! runs close-idea close issues "console" || fail "expected a closed conversation not to start close-idea"
