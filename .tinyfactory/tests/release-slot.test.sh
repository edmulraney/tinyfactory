#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/release-slot.sh: a build that never reached the engineer releases its slot.
. "$(dirname "$0")/helpers.sh"

# $T/fail holds the start of each call that should fail; what start-waiting.sh reads is as waiting_on_github says.
github() {
  : > "$T/fail"
  stub gh '
    while read -r pattern; do
      case "$*" in "$pattern"*) echo "gh: could not connect" >&2; exit 1 ;; esac
    done < "$T/fail"
    case "$*" in
      "issue edit "*|"issue comment "*) ;;
      *) waiting_on_github "$@" ;;
    esac'
}
release_slot() {
  run env GH_TOKEN=workflow-token GITHUB_REPOSITORY=owner/myapp GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=900 \
    "$scripts/release-slot.sh" "$@"
}

scenario "releases the slot, flags for a person and says the build never began"
github
release_slot 12
expect_status 0
expect_call "gh issue edit 12 --remove-label in-progress --add-label needs-human"
expect_first_line "gh issue comment 12 --body" "Add the \`ready\` label again: the build starts when a slot is free."
expect_call "The build of this ticket never began"
expect_call "its slot among the tickets in progress was given back. See https://github.com/owner/myapp/actions/runs/900"

scenario "says nothing more to a ticket that was told why it was not built"
github
release_slot 12 true
expect_status 0
expect_call "gh issue edit 12 --remove-label in-progress --add-label needs-human"
expect_no_call "gh issue comment"

scenario "an empty second argument is a ticket that was not notified"
github
release_slot 12 ""
expect_call "gh issue comment 12"

scenario "stops, and says the slot is still held, when the label cannot be taken off"
github
echo "issue edit" > "$T/fail"
release_slot 12
expect_status 1
expect_output "it holds a slot with no build until the label is removed by hand"
expect_no_call "gh issue comment"

scenario "stops when the ticket cannot be told, with the slot already released"
github
echo "issue comment" > "$T/fail"
release_slot 12
expect_status 1
expect_output "its slot was released, but it could not be notified"
expect_call "gh issue edit 12 --remove-label in-progress --add-label needs-human"

scenario "a ticket told why it was not built, with a ticket waiting with ready, starts the waiting ticket's build"
github
echo '[{"number":20},{"number":21},{"number":28},{"number":29}]' > "$T/issues"
echo '[{"number":31},{"number":30}]' > "$T/ready"
release_slot 12 true
expect_status 0
expect_call "gh workflow run implement.yml -f issue=30"
expect_no_call "issue=31"
[ "$(grep -n 'workflow run' "$T/calls" | cut -d: -f1)" -gt "$(grep -n 'issue edit 12' "$T/calls" | cut -d: -f1)" ] \
  || fail "expected the waiting ticket to be started after the slot was released"

scenario "a build that never began for a cause unknown starts no waiting ticket: its build could fail the same way"
github
echo '[{"number":30}]' > "$T/ready"
release_slot 12
expect_status 0
expect_call "gh issue comment 12"
expect_no_call "labels=ready"
expect_no_call "gh workflow run"

scenario "with five still in progress it starts no waiting ticket"
github
echo '[{"number":20},{"number":21},{"number":22},{"number":28},{"number":29}]' > "$T/issues"
echo '[{"number":30}]' > "$T/ready"
release_slot 12 true
expect_status 0
expect_no_call "gh workflow run"

scenario "a slot that could not be released starts no waiting ticket"
github
echo '[{"number":30}]' > "$T/ready"
echo "issue edit" > "$T/fail"
release_slot 12 true
expect_status 1
expect_no_call "labels=ready"
expect_no_call "gh workflow run"

while IFS='|' read -r words message; do
  scenario "stops with a message, the slot released, when this fails: gh $words"
  github
  echo '[{"number":30}]' > "$T/ready"
  echo "$words" > "$T/fail"
  release_slot 12 true
  expect_status 1
  expect_output "$message"
  expect_output "Issue #12 released its slot, and the tickets that wait with ready were not all started"
  expect_call "gh issue edit 12 --remove-label in-progress --add-label needs-human"
done <<'CALLS'
api repos/{owner}/{repo}/issues?state=open&labels=ready|the tickets labelled ready could not be read from GitHub
pr list|what is in progress could not be read from GitHub
workflow run implement.yml|the build of these waiting tickets could not be started: #30
CALLS

scenario "rejects anything that is not an issue number, and calls nothing"
github
release_slot "12 --add-label deployed"
expect_status 1
expect_output "is not an issue number"
expect_no_call "gh "

scenario "implement.yml releases the slot whenever the engineer never ran"
workflow="$root/.tinyfactory/workflows/implement.yml"
grep -qF "if: always() && steps.slot.outputs.start == 'true' && steps.agent.outcome == 'skipped'" "$workflow" \
  || fail "implement.yml has no step that runs when a slot was taken and the engineer was skipped"
grep -qF 'run: .tinyfactory/scripts/release-slot.sh "$ISSUE" "${{ steps.validate.outputs.notified }}"' "$workflow" \
  || fail "implement.yml does not run release-slot.sh with what validation commented on the ticket"
# A step's outcome is empty until its turn has come, so the condition holds only after it.
[ "$(grep -n 'release-slot.sh' "$workflow" | cut -d: -f1)" -gt "$(grep -n 'id: agent' "$workflow" | cut -d: -f1)" ] \
  || fail "implement.yml releases the slot before the engineer's step, where its outcome is not yet known"
grep -qF '      actions: write' "$workflow" || fail "implement.yml may not start the build of a ticket that waits"
grep -qF 'echo "notified=true" >> "$GITHUB_OUTPUT"' "$workflow" || fail "the validation step does not say that it commented on the ticket"
[ "$(grep -c -- '--remove-label in-progress' "$workflow")" -eq 0 ] \
  || fail "implement.yml takes in-progress off in a step of its own, which a failure before it would skip"
