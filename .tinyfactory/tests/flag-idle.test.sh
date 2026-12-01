#!/usr/bin/env bash
# Tests for flag-idle.sh: a ticket in flight that nothing works on is flagged once.
. "$(dirname "$0")/helpers.sh"
. "$(dirname "$0")/sessions-remote.sh"
export GITHUB_REPOSITORY=owner/repo
# The owner's runner is stopped unless a scenario writes its heartbeat.
unset AGENT_RUNNER AGENT_RUNNER_SEEN

# $T/issues and $T/pulls are what in-flight.sh reads; $T/issue-<n> and $T/pull-<n> answer for each one;
# $T/runs-<state> holds the runs in that state; $T/fail holds the start of each call that should fail.
# $T/comments-<ticket> holds the comments of a ticket, the record of a fix round's start among them.
# $T/jobs-<run> holds the jobs of a run; a run cancelled ends at once unless $T/never-ends exists.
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
      "api repos/{owner}/{repo}/actions/runs/"*"/jobs?per_page=100 --jq "*)
        id=${2#*runs/}; id=${id%%/*}
        [ -e "$T/jobs-$id" ] || echo "[]" > "$T/jobs-$id"
        json "$(jq "{jobs: .}" "$T/jobs-$id")" "$@" ;;
      "run cancel "*) : ;;
      "api repos/{owner}/{repo}/actions/runs/"*" --jq .status") [ -e "$T/never-ends" ] && echo in_progress || echo completed ;;
      "issue edit "*" --add-label needs-human --remove-label in-progress")
        jq -c --argjson n "$3" "map(select(.number != \$n))" "$T/issues" > "$T/issues.new" && mv "$T/issues.new" "$T/issues" ;;
      "issue edit "*" --add-label needs-human")
        jq -c ".labels += [{name: \"needs-human\"}]" "$T/issue-$3" > "$T/issue.new" && mv "$T/issue.new" "$T/issue-$3" ;;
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
# a_run <state> <workflow> <branch> [id] [run-name]
a_run() {
  jq -cn --arg name "$2" --arg branch "$3" --argjson id "${4:-1}" --arg title "${5:-$2}" \
    '{name: $name, head_branch: $branch, id: $id, html_url: "https://github.com/owner/repo/actions/runs/\($id)", display_title: $title}' >> "$T/runs-$1"
}
# a_job <run> <job> <label> <minutes queued> [status]: a job of the run.
a_job() {
  [ -e "$T/jobs-$1" ] || echo "[]" > "$T/jobs-$1"
  jq -c --arg name "$2" --arg label "$3" --argjson ago "$4" --arg status "${5:-queued}" \
    '. + [{name: $name, labels: [$label], status: $status, created_at: (now - $ago * 60 | todate)}]' "$T/jobs-$1" > "$T/jobs.new" && mv "$T/jobs.new" "$T/jobs-$1"
}
flags() { grep -c '^gh issue edit' "$T/calls" || true; }

scenario "flags a ticket idle past the hour, once, and says what was found"
github
ticket 64 300
pull 112 feat/64-three-in-flight 200
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_first_line "gh issue comment 64 --body" "Open the checks of pull request #112 and run again the job they show stopped: the pull request merges once its checks and reviews pass."
expect_call "Nothing is working on this ticket. It is in flight (pull request #112), no run is going or queued for it, and nothing has happened on it since "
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

scenario "a flagged ticket with no pull request gives its place to the ticket that waits with ready"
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

scenario "a flagged ticket whose pull request is open still holds its place: the ticket that waits is not started"
github
ticket 64 300
ticket 72 10
ticket 73 10
pull 111 feat/64-five-in-flight 200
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

scenario "a ticket that could not be flagged gave no place back: the tickets that wait are not looked for"
github
ticket 64 300
echo '[{"number":80}]' > "$T/ready"
echo "issue edit 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_no_call "labels=ready"
expect_no_call "gh workflow run"

scenario "a flagged ticket that could not be told why still gives its place to the one that waits"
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
pull 112 feat/64-three-in-flight 200
a_run in_progress ci feat/64-three-in-flight
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 has a run going or queued (ci)"
expect_no_call "gh issue edit"
expect_no_call "gh issue comment"

scenario "leaves a ticket whose run is queued, and flags the one beside it that has none"
github
ticket 64 300
pull 112 feat/64-three-in-flight 200
ticket 70 300
pull 113 fix/70-other 200
a_run queued ci feat/64-three-in-flight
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
pull 112 feat/64-three-in-flight 5000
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
pull 112 feat/64-three-in-flight 10
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 was touched 10 minutes ago"
expect_no_call "gh issue edit"

scenario "flags a ticket with no pull request, and says how to start its build"
github
ticket 64 61
run "$scripts/flag-idle.sh"
expect_status 0
expect_first_line "gh issue comment 64 --body" "Add the \`ready\` label again: a build starts when a place is free."
expect_call "Nothing is working on this ticket. It is in flight (being built), no run"
expect_call "No build of it is going."

scenario "flags a ticket whose build left a draft, and says how to start its build"
github
ticket 64 300
pull 130 feat/64-three-in-flight 200 MERGEABLE true
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "It is in flight (being built, in draft pull request #130)"
expect_first_line "gh issue comment 64 --body" "Add the \`ready\` label again: a build starts when a place is free."

scenario "a ticket cut short that waits with ready for a place is not idle: start-waiting.sh starts it"
github
echo '[{"number":64}]' > "$T/ready"
pull 130 feat/64-three-in-flight 200 MERGEABLE true
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: #64 waits with ready for a place"
expect_no_call "gh issue edit"
expect_no_call "gh issue comment"

head=5555555555555555555555555555555555555555
scenario "starts the fix round of a conflict nothing works on, having recorded the start on the ticket, and flags nothing"
github
ticket 64 300
pull 112 feat/64-three-in-flight 200 CONFLICTING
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
pull 112 feat/64-three-in-flight 200 CONFLICTING
run "$scripts/flag-idle.sh"
run "$scripts/flag-idle.sh"
expect_status 0
expect_calls 1 "gh workflow run fix.yml -f pr=112"
expect_call "gh issue edit 64 --add-label needs-human --remove-label in-progress"
expect_first_line "gh issue comment 64 --body" "Submit a \"Request changes\" review on pull request #112 saying how to fit it to \`main\`: that starts a fix round that is not one of the three."
expect_call "Pull request #112 conflicts with \`main\`, and the fix round the factory started for this commit left it so."

scenario "a start GitHub refuses is asked once, and the ticket is flagged with the page that starts the round"
github
ticket 64 300
pull 112 feat/64-three-in-flight 200 CONFLICTING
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
pull 112 feat/64-three-in-flight 200 CONFLICTING
echo "api repos/{owner}/{repo}/issues/64/comments -f" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "the comment that records its fix round's start could not be posted, so none was started"
expect_no_call "gh workflow run fix.yml"
expect_no_call "gh issue edit"

scenario "stops, with nothing started or flagged, when the earlier starts for a conflict cannot be read"
github
ticket 64 300
pull 112 feat/64-three-in-flight 200 CONFLICTING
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

scenario "says so when nothing is in flight"
github
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "Nothing is in flight: nothing to flag."
expect_no_call "gh issue"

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

# A ticket in flight whose ci run's review waits for the owner's runner, stopped since `seen` minutes ago.
stranded() {
  github
  ticket 64 30
  pull 112 feat/64-three-in-flight 30
  a_run in_progress ci feat/64-three-in-flight 900 "feat: Three in flight"
  a_job 900 checks ubuntu-latest 40 completed
  a_job 900 review agent-runner "${1:-30}"
  export AGENT_RUNNER=agent-runner AGENT_RUNNER_SEEN=$(($(date +%s) - ${2:-60} * 60))
}

scenario "runs again in full, once, a run whose agent job waits for a stopped runner, and flags its ticket the second time"
stranded
run "$scripts/flag-idle.sh"
expect_status 0
expect_first_line "gh api repos/{owner}/{repo}/issues/64/comments -f body=<!-- factory:runner-rerun -->Nothing" "to do: the factory cancelled run https://github.com/owner/repo/actions/runs/900 and is running it again in full, so that it chooses its runner again."
expect_call "Its \`review\` job waited 30 minutes for the owner's runner, whose heartbeat is stale."
expect_call "gh run cancel 900"
expect_call "gh run rerun 900"$'\n'
expect_no_call "--failed"
expect_output "running again: run https://github.com/owner/repo/actions/runs/900 of ticket #64, whose review job waited 30 minutes for the owner's runner"
expect_no_call "gh issue edit"
[ "$(grep -n -m1 'runner-rerun' "$T/calls" | cut -d: -f1)" -lt "$(grep -n -m1 '^gh run cancel' "$T/calls" | cut -d: -f1)" ] \
  || fail "expected the rerun to be recorded before the run is cancelled"
[ "$(grep -n -m1 '^gh run cancel' "$T/calls" | cut -d: -f1)" -lt "$(grep -n -m1 '^gh run rerun' "$T/calls" | cut -d: -f1)" ] \
  || fail "expected the run to be cancelled before it is run again"
# The next look finds it waiting again, with the record the first one left.
: > "$T/calls"
run "$scripts/flag-idle.sh"
expect_status 0
expect_no_call "gh run cancel"
expect_no_call "gh run rerun"
expect_call "gh issue edit 64 --add-label needs-human"$'\n'
expect_first_line "gh issue comment 64 --body" "Start \`pnpm runner\` on the owner's machine: run https://github.com/owner/repo/actions/runs/900 waits for it."
expect_call "A run of this ticket waited so once before, and the factory ran that one again in full."
expect_output "flagged: #64, whose run https://github.com/owner/repo/actions/runs/900 waits for the owner's runner a second time"

scenario "cancels, and does not run again, a ci run whose branch has a newer run waiting behind it"
stranded
a_run pending ci feat/64-three-in-flight 905
a_run pending ci feat/70-other 906
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh api repos/{owner}/{repo}/issues/64/comments -f body=<!-- factory:runner-rerun -->Nothing to do: the factory cancelled run https://github.com/owner/repo/actions/runs/900, so that the newer run https://github.com/owner/repo/actions/runs/905 of its pull request starts in its place."
expect_call "gh run cancel 900"
expect_no_call "gh run rerun"
expect_no_call "--jq .status"
expect_output "cancelled: run https://github.com/owner/repo/actions/runs/900 of ticket #64, whose review job waited 30 minutes for the owner's runner, so that its newer run https://github.com/owner/repo/actions/runs/905 starts"

scenario "runs again a ci run whose branch has only an older run listed"
stranded
a_run pending ci feat/64-three-in-flight 899
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh run rerun 900"

scenario "runs again a run waiting for a runner that was stopped with Ctrl-C, which deleted both variables"
stranded
unset AGENT_RUNNER AGENT_RUNNER_SEEN
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh run rerun 900"

scenario "leaves a job that waits for the owner's runner while its heartbeat is fresh: the runner is busy"
stranded 30 1
run "$scripts/flag-idle.sh"
expect_status 0
expect_no_call "/jobs"
expect_no_call "gh run cancel"

scenario "leaves a job that has waited under 10 minutes"
stranded 9
run "$scripts/flag-idle.sh"
expect_status 0
expect_no_call "gh run cancel"
expect_no_call "runner-rerun"

scenario "leaves a job that waits for GitHub's runner, and one that is not an agent's"
github
ticket 64 30
pull 112 feat/64-three-in-flight 30
a_run in_progress ci feat/64-three-in-flight 900
a_job 900 review ubuntu-latest 300
a_job 900 e2e agent-runner 300
run "$scripts/flag-idle.sh"
expect_status 0
expect_no_call "gh run cancel"

scenario "finds the ticket of a build by its run-name, and of a fix round by its pull request's"
stranded
: > "$T/runs-in_progress"
ticket 70 30
pull 113 fix/70-other 30
a_run queued implement main 901 "implement #64"
a_job 901 implement agent-runner 30
a_run in_progress fix main 902 "fix #113"
a_job 902 fix agent-runner 30
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh api repos/{owner}/{repo}/issues/64/comments -f body=<!-- factory:runner-rerun -->"
expect_call "gh api repos/{owner}/{repo}/issues/70/comments -f body=<!-- factory:runner-rerun -->"
expect_call "gh run rerun 901"
expect_call "gh run rerun 902"

scenario "runs again a ticket's first build, whose ticket is labelled in-progress only once the build's job runs"
github
echo '[{"number":64}]' > "$T/ready"
jq -cn '{updatedAt: (now - 1800 | todate), labels: [{name: "ready"}]}' > "$T/issue-64"
a_run queued implement main 901 "implement #64"
a_job 901 implement agent-runner 30
export AGENT_RUNNER=agent-runner AGENT_RUNNER_SEEN=$(($(date +%s) - 3600))
run "$scripts/flag-idle.sh"
expect_status 0
expect_call "gh api repos/{owner}/{repo}/issues/64/comments -f body=<!-- factory:runner-rerun -->"
expect_call "gh run rerun 901"
expect_output "Nothing is in flight: nothing to flag."

scenario "leaves a run that names no ticket in flight"
stranded
: > "$T/runs-in_progress"
a_run in_progress fix main 902 "fix #200"
a_job 902 fix agent-runner 30
a_run in_progress implement main 903
a_job 903 implement agent-runner 30
a_run in_progress ci feat/99-closed 904
a_job 904 review agent-runner 30
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: run https://github.com/owner/repo/actions/runs/902 waits for the owner's runner, and names no ticket in flight"
expect_output "left: run https://github.com/owner/repo/actions/runs/903 waits for the owner's runner, and names no ticket in flight"
expect_output "left: run https://github.com/owner/repo/actions/runs/904 waits for the owner's runner, and names no ticket in flight"
expect_no_call "gh run cancel"

scenario "leaves a run whose ticket waits for a person"
stranded
ticket 64 30 needs-human
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "left: run https://github.com/owner/repo/actions/runs/900 waits for the owner's runner, and its ticket #64 waits for a person"
expect_no_call "gh run cancel"
expect_no_call "gh issue edit"

scenario "a rerun that cannot be recorded cancels nothing, and fails"
stranded
echo "api repos/{owner}/{repo}/issues/64/comments -f" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "the comment that records running it again could not be posted on ticket #64, so it was left."
expect_no_call "gh run cancel"

scenario "a run GitHub does not cancel is not run again, and the next look flags its ticket"
stranded
echo "run cancel" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "GitHub did not cancel it, so it was not run again."
expect_no_call "gh run rerun"
: > "$T/fail"
run "$scripts/flag-idle.sh"
expect_call "gh issue edit 64 --add-label needs-human"

scenario "a cancelled run that does not end is not run again"
stranded
touch "$T/never-ends"
stub sleep ':'
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "was cancelled, and GitHub did not say within a minute that it had ended, so it was not run again."
expect_calls 6 "--jq .status"
expect_no_call "gh run rerun"

scenario "fails when GitHub does not run the cancelled run again"
stranded
echo "run rerun 900" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "Run https://github.com/owner/repo/actions/runs/900 was cancelled for the owner's runner, and GitHub did not run it again."

scenario "fails when the second wait cannot be flagged, or told why"
stranded
echo '[{"id":1,"user":{"login":"github-actions[bot]"},"body":"<!-- factory:runner-rerun -->Nothing to do"}]' > "$T/comments-64"
echo "issue edit 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "needs-human could not be added to it."
expect_no_call "gh issue comment 64"
echo "issue comment 64" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "but it could not be told why."

for words in "api repos/{owner}/{repo}/actions/runs/900/jobs" "issue view 64" "api repos/{owner}/{repo}/issues/64/comments?per_page"; do
  scenario "runs nothing again, and flags nothing, when this fails: gh $words"
  stranded
  echo "$words" > "$T/fail"
  run "$scripts/flag-idle.sh"
  expect_status 1
  expect_output "so nothing was flagged."
  expect_no_call "gh run cancel"
  expect_no_call "gh issue edit"
done

scenario "implement and fix name their run, which the look reads the ticket from"
grep -qxF 'run-name: "implement #${{ github.event.issue.number || inputs.issue }}"' "$root/.tinyfactory/workflows/implement.yml" \
  || fail "expected implement.yml to name each run after its ticket"
grep -qxF 'run-name: "fix #${{ inputs.pr }}"' "$root/.tinyfactory/workflows/fix.yml" \
  || fail "expected fix.yml to name each run after its pull request"

workflow="$root/.tinyfactory/workflows/flag-idle.yml"
scenario "the workflow runs rerun-refused.sh first, then missed-reviews.sh and flag-idle.sh, each even when a step before it failed"
steps=$(grep -n 'run: .tinyfactory/scripts/' "$workflow" | sed 's/.*run: //' | tr '\n' ';')
[ "$steps" = ".tinyfactory/scripts/rerun-refused.sh;.tinyfactory/scripts/missed-reviews.sh;.tinyfactory/scripts/flag-idle.sh;" ] \
  || fail "expected rerun-refused.sh, missed-reviews.sh, then flag-idle.sh, got: $steps"
for script in missed-reviews flag-idle; do
  grep -B6 "run: .tinyfactory/scripts/$script.sh" "$workflow" | grep -qF 'if: ${{ !cancelled() }}' \
    || fail "expected the $script.sh step to run after a failed step"
done

scenario "the workflow's token may do what the two scripts need"
for permission in "issues: write" "pull-requests: read" "actions: write" "checks: read" "contents: write"; do
  grep -qF "      $permission" "$workflow" || fail "expected the permission: $permission"
done

scenario "while the Claude usage limit holds every agent an idle ticket is not flagged: nothing works on it until the limit resets"
github
ticket 12 600
echo 99999999999 > "$T/usage-limit"
run "$scripts/flag-idle.sh"
expect_status 0
expect_output "The Claude usage limit holds every agent until 5138-11-16 09:46 UTC: nothing was started again."
expect_output "Nothing was flagged: what the usage limit held is not idle."
expect_no_call "gh issue edit"
expect_no_call "labels=in-progress"

scenario "the first look after the limit resets starts again what it held, and flags nothing: the runs it started are not yet listed"
sessions_remote sessions
github
hold_is 1000000000 "run 44" "failed 45"
ticket 12 600
echo '[{"number":30}]' > "$T/ready"
run "$scripts/flag-idle.sh"
expect_status 0
[ -z "$(the_hold)" ] || fail "expected the hold to be gone from the sessions branch, got: $(the_hold)"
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

scenario "flags nothing, and fails, when what the usage limit held could not all be started again"
sessions_remote sessions
github
hold_is 1000000000 "run 44"
ticket 12 600
echo "run rerun 44" > "$T/fail"
run "$scripts/flag-idle.sh"
expect_status 1
expect_output "What the Claude usage limit held could not all be started again, so nothing was flagged."
expect_no_call "gh issue edit"
