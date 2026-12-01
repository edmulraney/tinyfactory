#!/usr/bin/env bash
# Tests for flag-idle.sh: a ticket in progress that nothing works on is flagged once.
. "$(dirname "$0")/helpers.sh"
. "$(dirname "$0")/sessions-remote.sh"
export GITHUB_REPOSITORY=owner/repo

# $T/issues and $T/pulls are what in-progress.sh reads; $T/issue-<n> and $T/pull-<n> answer for each one;
# $T/runs-<state> holds the runs in that state; $T/fail holds the start of each call that should fail.
# $T/comments-<ticket> holds the comments of a ticket, the record of a fix round's start among them.
# A flagged ticket leaves $T/issues, as the label's removal has it leave flight; $T/ready is as waiting_on_github says.
github() {
  echo '[]' > "$T/issues"
  echo '[]' > "$T/pulls"
  : > "$T/fail"
  stub gh '
    while IFS= read -r words; do
      case "$*" in "$words"*) echo "gh: failed: $*" >&2; exit 1 ;; esac
    done < "$T/fail"
    case "$*" in
      "api repos/{owner}/{repo}/issues?state=open&labels=in-progress&per_page=100 --paginate --jq "*) json "$(cat "$T/issues")" "$@" ;;
      "pr list --state open --limit 100 --json number,headRefName,author,labels,isDraft") cat "$T/pulls" ;;
      "api --method GET repos/{owner}/{repo}/actions/runs -f status="*" -f per_page=100 --jq "*)
        state=${6#status=}
        [ -e "$T/runs-$state" ] || : > "$T/runs-$state"
        json "$(jq -s "{workflow_runs: .}" "$T/runs-$state")" "$@" ;;
      "issue view "*" --json labels,updatedAt --jq "*) json "$(cat "$T/issue-$3")" "$@" ;;
      "pr view "*" --json updatedAt,headRefName,headRefOid,mergeable,isDraft --jq "*) json "$(cat "$T/pull-$3")" "$@" ;;
      "api repos/{owner}/{repo}/issues/"*"/comments?per_page=100 --paginate --jq "*)
        pr=${2#*issues/}; pr=${pr%%/*}
        [ -e "$T/comments-$pr" ] || echo "[]" > "$T/comments-$pr"
        json "$(cat "$T/comments-$pr")" "$@" ;;
      "api repos/{owner}/{repo}/issues/"*"/comments -f body="*)
        pr=${2#*issues/}; pr=${pr%%/*}
        jq -nc --arg body "${4#body=}" "[{id: 1, user: {login: \"github-actions[bot]\"}, body: \$body}]" > "$T/comments-$pr" ;;
      "workflow run fix.yml -f pr="*) : ;;
      "issue edit "*" --add-label needs-human --remove-label in-progress")
        jq -c --argjson n "$3" "map(select(.number != \$n))" "$T/issues" > "$T/issues.new" && mv "$T/issues.new" "$T/issues" ;;
      "issue comment "*) : ;;
      "run rerun "*) : ;;
      *) waiting_on_github "$@" ;;
    esac'
}
# ticket <number> <minutes since it was touched> [label]: an issue labelled in-progress.
ticket() {
  jq -c --argjson number "$1" '. + [{number: $number}]' "$T/issues" > "$T/issues.new" && mv "$T/issues.new" "$T/issues"
  jq -cn --argjson ago "$2" --arg label "${3:-}" \
    '{updatedAt: (now - $ago * 60 | todate), labels: ([{name: "in-progress"}] + (if $label == "" then [] else [{name: $label}] end))}' > "$T/issue-$1"
}
# pull <number> <branch> <minutes since it was touched> [mergeable] [draft] [label]: an open pull request of the factory's.
pull() {
  jq -c --argjson number "$1" --arg branch "$2" --argjson draft "${5:-false}" --arg label "${6:-}" \
    '. + [{number: $number, headRefName: $branch, author: {login: "app/claude"}, isDraft: $draft,
      labels: (if $label == "" then [] else [{name: $label}] end)}]' "$T/pulls" > "$T/pulls.new" && mv "$T/pulls.new" "$T/pulls"
  jq -cn --arg branch "$2" --argjson ago "$3" --arg mergeable "${4:-MERGEABLE}" --argjson draft "${5:-false}" \
    '{updatedAt: (now - $ago * 60 | todate), headRefName: $branch, headRefOid: ("5" * 40), mergeable: $mergeable, isDraft: $draft}' > "$T/pull-$1"
}
a_run() { jq -cn --arg name "$2" --arg branch "$3" '{name: $name, head_branch: $branch}' >> "$T/runs-$1"; }
flags() { grep -c '^gh issue edit' "$T/calls" || true; }

scenario "flags a ticket idle past the hour, once, and says what was found"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_first_line "gh issue comment 64 --body" "Open the checks of pull request #112 and rerun the job they show stopped: the pull request merges once its checks and reviews pass."
expect_call "Nothing is working on this ticket. It is in progress (pull request #112), no run is going or queued for it, and nothing has happened on it since "
expect_call ", 200 minutes ago. Pull request #112 is ready for review"
expect_output "flagged: #64 (pull request #112), last touched 200 minutes ago"
[ "$(flags)" = 1 ] || fail "expected one flag, got $(flags)"
# The next look finds the label the first one left.
: > "$T/calls"
ticket 64 0 needs-human
jq -c 'map(select(.number != 64))' "$T/issues" | jq -c 'unique' > "$T/issues.new" && mv "$T/issues.new" "$T/issues"
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 waits for a person"
expect_no_call "gh issue edit"
expect_no_call "gh issue comment"

scenario "a flagged ticket with no pull request gives its slot to the ticket that waits with ready"
github
ticket 64 300
ticket 72 10
ticket 73 10
pull 112 feat/70-other 10
pull 113 feat/71-another 10
echo '[{"number":81},{"number":80}]' > "$T/ready"
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_call "gh workflow run implement.yml -f issue=80"
expect_no_call "issue=81"
expect_output "started the build of issue #80, which waited with ready"
[ "$(grep -n 'workflow run' "$T/calls" | cut -d: -f1)" -gt "$(grep -n 'issue comment 64' "$T/calls" | cut -d: -f1)" ] \
  || fail "expected the waiting ticket to be started after the idle one was flagged and told"

scenario "a flagged ticket whose pull request is open still holds its slot: the ticket that waits is not started"
github
ticket 64 300
ticket 72 10
ticket 73 10
pull 111 feat/64-five-in-progress 200
pull 112 feat/70-other 10
pull 113 feat/71-another 10
echo '[{"number":80}]' > "$T/ready"
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "flagged: #64"
expect_output "5 tickets are being built or checked, so no waiting ticket was started"
expect_no_call "gh workflow run"

scenario "with nothing flagged, the tickets that wait are not looked for"
github
ticket 64 10
echo '[{"number":80}]' > "$T/ready"
run "$scripts/flag-idle.sh"
expect_status 0
expect_no_call "labels=ready"
expect_no_call "gh workflow run"

scenario "a ticket that could not be flagged gave no slot back: the tickets that wait are not looked for"
github
ticket 64 300
echo '[{"number":80}]' > "$T/ready"
echo "issue edit 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_no_call "labels=ready"
expect_no_call "gh workflow run"

scenario "a flagged ticket that could not be told why still gives its slot to the one that waits"
github
ticket 64 300
echo '[{"number":80}]' > "$T/ready"
echo "issue comment 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_call "gh workflow run implement.yml -f issue=80"

while IFS='|' read -r words message; do
  scenario "fails with a message, the idle ticket flagged and told, when this fails: gh $words"
  github
  ticket 64 300
  echo '[{"number":80}]' > "$T/ready"
  echo "$words" > "$T/fail"
  run "$scripts/flag-idle.sh"
  expect_status 1
  expect_output "$message"
  expect_output "Tickets were flagged, and the tickets that wait with ready were not all started"
  expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
  expect_call "gh issue comment 64"
done <<'CALLS'
api repos/{owner}/{repo}/issues?state=open&labels=ready|the tickets labelled ready could not be read from GitHub
api repos/{owner}/{repo}/issues/80/events|when issue #80 was labelled ready could not be read from GitHub
workflow run implement.yml|the build of these waiting tickets could not be started: #80
CALLS

scenario "leaves a ticket whose pull request has a ci run going"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200
a_run in_progress ci feat/64-three-in-progress
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 has a run going or queued (ci)"
expect_no_call "gh issue edit"
expect_no_call "gh issue comment"

scenario "leaves a ticket whose run is queued, and flags the one beside it that has none"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200
ticket 70 300
pull 113 fix/70-other 200
a_run queued ci feat/64-three-in-progress
a_run in_progress retro main
a_run in_progress flag-idle main
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 has a run going or queued (ci)"
expect_output "flagged: #70"
expect_no_call "gh issue edit 64"
expect_call "gh issue edit 70 --add-label needs-human --remove-label in-progress"

for workflow in implement fix approve-merge merge-group; do
  scenario "leaves every ticket while a run of $workflow is going: it names no ticket"
  github
  ticket 64 300
  ticket 70 300
  pull 113 fix/70-other 200
  a_run in_progress "$workflow" main
  run "$scripts/flag-idle.sh"
  expect_status 0
  expect_output "left: #64 has a run going or queued ($workflow)"
  expect_output "left: #70 has a run going or queued ($workflow)"
  expect_no_call "gh issue edit"
done

for state in queued in_progress waiting requested pending; do
  scenario "asks for the runs that are $state"
  github
  ticket 64 300
  a_run "$state" implement main
  run "$scripts/flag-idle.sh"
  expect_status 0
  expect_output "left: #64 has a run going or queued"
  expect_no_call "gh issue edit"
done

scenario "leaves a pull request that waits for a person, and reads nothing more of it"
github
pull 111 fix/57-fits-main 5000 MERGEABLE false needs-human
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #57 waits for a person"
expect_no_call "gh issue view"
expect_no_call "gh issue edit"

scenario "leaves a ticket flagged for a person whose pull request carries no flag"
github
ticket 64 5000 needs-human
pull 112 feat/64-three-in-progress 5000
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 waits for a person"
expect_no_call "gh issue edit"

scenario "leaves a ticket touched inside the hour"
github
ticket 64 59
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 was touched 59 minutes ago"
expect_no_call "gh issue edit"

scenario "leaves a ticket whose pull request was touched inside the hour, however old the issue"
github
ticket 64 5000
pull 112 feat/64-three-in-progress 10
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 was touched 10 minutes ago"
expect_no_call "gh issue edit"

scenario "flags a ticket with no pull request, and says how to start its build"
github
ticket 64 61
run "$scripts/flag-idle.sh"
expect_status 0
expect_first_line "gh issue comment 64 --body" "Add the \`ready\` label again: a build starts when a slot is free."
expect_call "Nothing is working on this ticket. It is in progress (being built), no run"
expect_call "No build of it is going."

scenario "flags a ticket whose build left a draft, and says how to start its build"
github
ticket 64 300
pull 130 feat/64-three-in-progress 200 MERGEABLE true
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "It is in progress (being built, in draft pull request #130)"
expect_first_line "gh issue comment 64 --body" "Add the \`ready\` label again: a build starts when a slot is free."

scenario "an interrupted ticket that waits with ready for a slot is not idle: start-waiting.sh starts it"
github
echo '[{"number":64}]' > "$T/ready"
pull 130 feat/64-three-in-progress 200 MERGEABLE true
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 waits with ready for a slot"
expect_no_call "gh issue edit"
expect_no_call "gh issue comment"

head=5555555555555555555555555555555555555555
scenario "starts the fix round of a conflict nothing works on, having recorded the start on the ticket, and flags nothing"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200 CONFLICTING
run "$scripts/flag-idle.sh"
expect_status 0
expect_first_line "gh api repos/{owner}/{repo}/issues/64/comments -f body=<!-- factory:conflict-started $head -->Nothing" "to do: the factory is starting a fix round of pull request #112, which fits its branch to \`main\`."
expect_no_call "gh api repos/{owner}/{repo}/issues/112/comments"
expect_calls 1 "gh workflow run fix.yml -f pr=112"
expect_output "started: a fix round for pull request #112 of ticket #64, which conflicts with main"
expect_no_call "gh issue edit"
expect_no_call "gh issue comment"
[ "$(grep -n -m1 'conflict-started' "$T/calls" | cut -d: -f1)" -lt "$(grep -n -m1 '^gh workflow run fix.yml' "$T/calls" | cut -d: -f1)" ] \
  || fail "expected the start to be recorded before the round is started"

scenario "a conflict left after the round the factory started for that commit is flagged, with the review that starts the owner's round, and no second start"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200 CONFLICTING
run "$scripts/flag-idle.sh"
run "$scripts/flag-idle.sh"
expect_status 0
expect_calls 1 "gh workflow run fix.yml -f pr=112"
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_first_line "gh issue comment 64 --body" "Submit a \"Request changes\" review on pull request #112 saying how to fit it to \`main\`: that starts a fix round that is not one of the three."
expect_call "Pull request #112 conflicts with \`main\`, and the fix round the factory started for this commit left it so."

scenario "a start GitHub rejects is asked once, and the ticket is flagged with the page that starts the round"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200 CONFLICTING
echo "workflow run fix.yml" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 0
expect_calls 1 "gh workflow run fix.yml -f pr=112"
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_first_line "gh issue comment 64 --body" "Start a fix round on the [\`fix\` workflow's page](https://github.com/owner/repo/actions/workflows/fix.yml), where \"Run workflow\" starts it with \`pr\` set to \`112\`: it fits the branch to \`main\`."
expect_call "Pull request #112 conflicts with \`main\`, and GitHub did not start the fix round the factory asked for."
run "$scripts/flag-idle.sh"
expect_calls 1 "gh workflow run fix.yml -f pr=112"

scenario "a start that cannot be recorded starts no round, flags nothing and fails"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200 CONFLICTING
echo "api repos/{owner}/{repo}/issues/64/comments -f" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "the comment that records its fix round's start could not be posted, so none was started"
expect_no_call "gh workflow run fix.yml"
expect_no_call "gh issue edit"

scenario "stops, with nothing started or flagged, when the earlier starts for a conflict cannot be read"
github
ticket 64 300
pull 112 feat/64-three-in-progress 200 CONFLICTING
echo "api repos/{owner}/{repo}/issues/64/comments?per_page" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "Whether a fix round was started before for the conflict of pull request #112 could not be read, so nothing was flagged."
expect_no_call "gh workflow run fix.yml"
expect_no_call "gh issue edit"

scenario "names the run that found it, in a workflow"
github
ticket 64 300
GITHUB_RUN_ID=9 GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=owner/repo run "$scripts/flag-idle.sh"
expect_status 0
expect_call "Found by https://github.com/owner/repo/actions/runs/9"

scenario "leaves a pull request that names no ticket: there is none to flag"
github
pull 120 chore/tidy-things 5000
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: pull request #120, which names no ticket"
expect_no_call "gh issue edit"
expect_output "nothing to flag"

scenario "says so when nothing is in progress"
github
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "Nothing is in progress: nothing to flag."
expect_no_call "actions/runs"

# A failed read flags nothing, not even the idle ticket read before it.
for words in "api repos/{owner}/{repo}/issues?state=open&labels=in-progress" "pr list" "api --method GET repos/{owner}/{repo}/actions/runs -f status=queued" \
  "api --method GET repos/{owner}/{repo}/actions/runs -f status=pending" "issue view 70" "pr view 113"; do
  scenario "flags nothing, and says so, when this fails: gh $words"
  github
  ticket 64 300
  ticket 70 300
  pull 113 fix/70-other 200
  echo "$words" > "$T/fail"
  run "$scripts/flag-idle.sh"
  expect_status 1
  expect_output "so nothing was flagged."
  expect_no_call "gh issue edit"
  expect_no_call "gh issue comment"
done

scenario "a failed read is not taken for no run going"
github
ticket 64 300
a_run in_progress implement main
echo "api --method GET repos/{owner}/{repo}/actions/runs -f status=in_progress" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "The runs that are in_progress could not be read from GitHub, so nothing was flagged."
expect_no_call "gh issue edit"

scenario "stops when GitHub answers a time that is not one"
github
ticket 64 300
echo '{"updatedAt":"yesterday","labels":[]}' > "$T/issue-64"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "When ticket #64 was last touched (yesterday) could not be worked out, so nothing was flagged."
expect_no_call "gh issue edit"

scenario "says a ticket was not flagged when the label cannot be added, tells it nothing, and flags the next"
github
ticket 64 300
ticket 70 300
echo "issue edit 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "needs-human could not be added to it: it was not flagged."
expect_no_call "gh issue comment 64"
expect_call "gh issue edit 70 --add-label needs-human --remove-label in-progress"
expect_call "gh issue comment 70"

scenario "fails when a flagged ticket cannot be told why"
github
ticket 64 300
echo "issue comment 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_output "Ticket #64 was flagged needs-human, with nothing working on it, but it could not be told why."

workflow="$root/.tinyfactory/workflows/flag-idle.yml"
scenario "the workflow runs rerun-billing-blocked.sh first, then missed-reviews.sh and flag-idle.sh, each even when a step before it failed"
steps=$(grep -n 'run: .tinyfactory/scripts/' "$workflow" | sed 's/.*run: //' | tr '\n' ';')
[ "$steps" = ".tinyfactory/scripts/rerun-billing-blocked.sh;.tinyfactory/scripts/missed-reviews.sh;.tinyfactory/scripts/flag-idle.sh;" ] \
  || fail "expected rerun-billing-blocked.sh, missed-reviews.sh, then flag-idle.sh, got: $steps"
for script in missed-reviews flag-idle; do
  grep -B4 "run: .tinyfactory/scripts/$script.sh" "$workflow" | grep -qF 'if: ${{ !cancelled() }}' \
    || fail "expected the $script.sh step to run after a failed step"
done

scenario "the workflow's token may do what the two scripts need"
for permission in "issues: write" "pull-requests: read" "actions: write" "checks: read" "contents: write"; do
  grep -qF "      $permission" "$workflow" || fail "expected the permission: $permission"
done

scenario "while the Claude usage limit is reached an idle ticket is not flagged: nothing works on it until the limit resets"
github
ticket 12 600
echo 99999999999 > "$T/usage-limit"
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "The Claude usage limit is reached until 5138-11-16 09:46 UTC: nothing was started again."
expect_output "Nothing was flagged: what the usage limit queued is not idle."
expect_no_call "gh issue edit"
expect_no_call "labels=in-progress"

scenario "the first look after the limit resets starts again what it held, and flags nothing: the runs it started are not yet listed"
sessions_remote sessions
github
limit_is 1000000000 "run 44" "failed 45"
ticket 12 600
echo '[{"number":30}]' > "$T/ready"
run "$scripts/flag-idle.sh"
expect_status 0
[ -z "$(the_limit)" ] || fail "expected the hold to be gone from the sessions branch, got: $(the_limit)"
expect_call "gh run rerun 44"
expect_call "gh run rerun 45 --failed"
expect_call "gh workflow run implement.yml -f issue=30"
expect_no_call "gh issue edit"

scenario "the look after that flags an idle ticket as before"
github
ticket 12 600
GITHUB_RUN_ID=9 GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=owner/repo run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh issue edit 12 --add-label needs-human --remove-label in-progress"

scenario "flags nothing, and fails, when what the usage limit queued could not all be started again"
sessions_remote sessions
github
limit_is 1000000000 "run 44"
ticket 12 600
echo "run rerun 44" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "What the Claude usage limit queued could not all be started again, so nothing was flagged."
expect_no_call "gh issue edit"
