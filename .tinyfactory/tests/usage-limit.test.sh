#!/usr/bin/env bash
# Tests for usage-limit.sh: the limit the Claude usage limit puts on every agent, kept on the sessions branch.
. "$(dirname "$0")/helpers.sh"
. "$(dirname "$0")/sessions-remote.sh"

ahead=99999999999
ahead_in_words="5138-11-16 09:46 UTC"
passed=1000000000

# github [sessions]: the repo on GitHub, with a sessions branch when asked. $T/fail lists the gh calls that fail,
# by their first words; $T/posted keeps each comment. Issue #12 carries ready, and what else start-waiting.sh
# reads is as waiting_on_github says.
github() {
  sessions_remote "${1:-}"
  : > "$T/fail"; : > "$T/posted"; : > "$T/outputs"
  export GITHUB_RUN_ID=900 GITHUB_OUTPUT="$T/outputs" GITHUB_EVENT_NAME=issues
  stub gh '
    while IFS= read -r words; do
      case "$*" in "$words"*) echo "gh: could not connect" >&2; exit 1 ;; esac
    done < "$T/fail"
    case "$*" in
      "issue comment "*" --body "*) printf "#%s: %s\n" "$3" "$5" >> "$T/posted" ;;
      "run rerun "*) ;;
      "issue view 12 --json labels "*) json "{\"labels\":[{\"name\":\"ready\"}]}" "$@" ;;
      "api repos/{owner}/{repo}/issues/12 --jq .user.login"*) json "{\"user\":{\"login\":\"github-actions[bot]\"}}" "$@" ;;
      "issue edit 12 "*) ;;
      "api repos/{owner}/{repo}/issues/events?per_page=100 "*) json "[]" "$@" ;;
      *) waiting_on_github "$@" ;;
    esac'
}
limit() { run "$scripts/usage-limit.sh" "$@"; }
expect_silent() { [ -z "$out" ] || fail "expected it to print nothing"; }
expect_limit() { [ "$(the_limit)" = "$1" ] || fail "expected the sessions branch to hold: $1"$'\n'"it holds: $(the_limit)"; }
expect_posted() { [[ "$(cat "$T/posted")" == *"$1"* ]] || fail "expected the comment: $1"$'\n'"posted: $(cat "$T/posted")"; }
expect_written() { [ "$(cat "$T/outputs")" = "$1" ] || fail "expected the step's outputs to be: $1"$'\n'"they are: $(cat "$T/outputs")"; }

scenario "a reset time ahead rejects a build and a review with that time and leaves a limit-ended fix round uncounted; once resume.yml's step lifts it, both start"
github sessions
echo '[{"number":12}]' > "$T/ready"
limit set "$ahead"
expect_status 0
run "$scripts/start-build.sh" 12
expect_status 0
expect_output "not started: the Claude usage limit is reached until $ahead_in_words, so issue #12 waits with ready"
expect_written "start=false"
expect_posted "#12: Waiting: the Claude usage limit covers the whole account, and no agent starts until it resets on $ahead_in_words."
expect_no_call "gh issue edit"
: > "$T/outputs"
limit wait 7 "Adam's review" failed
expect_status 1
expect_output "the Claude usage limit is reached until $ahead_in_words: Adam's review starts after it"
expect_written "limited=true"$'\n'"queued=true"
expect_posted "#7: Nothing to do: Adam's review starts after the Claude usage limit resets on $ahead_in_words."
echo '[{"type":"result","is_error":true,"terminal_reason":"api_error","api_error":"usage_limit_reached","session_id":"abc-123"}]' > "$T/execution.json"
: > "$T/calls"
run "$scripts/record-fix-round.sh" 7 "$T/execution.json"
expect_status 0
expect_output "the Claude usage limit ended the fix round on pull request #7: it is not counted"
[ ! -s "$T/calls" ] || fail "expected no marker to be written, and GitHub not to be called"
# What resume.yml runs.
: > "$T/outputs"
limit resume now
expect_status 0
expect_limit ""
expect_call "gh run rerun 900 --failed"
expect_call "gh workflow run implement.yml -f issue=12"
run "$scripts/start-build.sh" 12
expect_status 0
expect_written "start=true"
: > "$T/outputs"; : > "$T/posted"
limit wait 7 "Adam's review" failed
expect_status 0
expect_silent
expect_written ""
[ ! -s "$T/posted" ] || fail "expected a review that starts to be told nothing"

scenario "check: prints nothing when no limit is recorded, or when the repo has no sessions branch yet"
github sessions
limit check
expect_status 0
expect_silent
github
limit check
expect_status 0
expect_silent

scenario "check: prints when the limit resets while that time is ahead, and nothing once it has passed"
github sessions
limit_is "$ahead"
limit check
expect_status 0
expect_output "$ahead_in_words"
limit_is "$passed" "run 44"
limit check
expect_status 0
expect_silent

scenario "check: a read that fails is not 'no limit'"
github sessions
echo "api repos/{owner}/{repo}/contents/usage-limit" > "$T/fail"
limit check
expect_status 1
expect_output "Whether the Claude usage limit is reached could not be read from the sessions branch."

scenario "set: records the reset time, prints it in words, and makes the sessions branch when there is none"
github
limit set "$ahead"
expect_status 0
expect_output "$ahead_in_words"
expect_limit "$ahead"
[ "$(on_github log -1 --format=%s sessions)" = "usage limit: no agent starts until $ahead_in_words" ] || fail "expected the commit to say until when"

scenario "set: keeps the later of two reset times, and the runs that wait"
github sessions
limit_is "$ahead" "run 44" "failed 45"
limit set "$passed"
expect_status 0
expect_output "$ahead_in_words"
expect_limit "$ahead"$'\n'"run 44"$'\n'"failed 45"
limit set 99999999999
limit set 100000000000
expect_limit "100000000000"$'\n'"run 44"$'\n'"failed 45"

scenario "set: a push that loses a race is made again on what the winner left"
github sessions
rejects_pushes 2
limit set "$ahead"
expect_status 0
expect_limit "$ahead"

scenario "set: stops with a message when the time cannot be written, and when it is given none"
github sessions
rejects_pushes
limit set "$ahead"
expect_status 1
expect_output "The Claude usage limit resets on $ahead_in_words, and that could not be written to the sessions branch, so nothing holds the other agents until then."
limit set tomorrow
expect_status 1
expect_output "Usage: usage-limit.sh"

scenario "wait: with no limit holding it says nothing, writes nothing and notifies nobody"
github sessions
limit_is "$passed"
limit wait 7 "a fix round"
expect_status 0
expect_silent
expect_written ""
expect_limit "$passed"
expect_no_call "gh issue comment"

scenario "wait: limited, a run is queued once, its pull request is told what to do, and the step passes"
github sessions
limit_is "$ahead"
limit wait 7 "a fix round"
expect_status 0
expect_output "the Claude usage limit is reached until $ahead_in_words: a fix round starts after it"
expect_written "limited=true"$'\n'"queued=true"
expect_limit "$ahead"$'\n'"run 900"
expect_first_line "gh issue comment 7 --body" "Nothing to do: a fix round starts after the Claude usage limit resets on $ahead_in_words."
expect_posted "If the limit was lifted sooner, start everything that waits at once on the [\`resume\` workflow's page](https://github.com/owner/repo/actions/workflows/resume.yml), where \"Run workflow\" starts it."
limit wait 7 "a fix round"
expect_limit "$ahead"$'\n'"run 900"

scenario "wait: with failed the step fails, and the run is kept as one whose failed jobs alone are rerun"
github sessions
limit_is "$ahead" "run 44"
limit wait 7 "Ryan's review" failed
expect_status 1
expect_written "limited=true"$'\n'"queued=true"
expect_limit "$ahead"$'\n'"run 44"$'\n'"failed 900"

scenario "wait: a run with no ticket or pull request is queued and notifies nobody"
github sessions
limit_is "$ahead"
limit wait "" "the retro"
expect_status 0
expect_output "the retro starts after it"
expect_limit "$ahead"$'\n'"run 900"
expect_no_call "gh issue comment"

scenario "wait: when the limit cannot be read the step fails, marked limited so that a review's failed job starts no fix round"
github sessions
echo "api repos/{owner}/{repo}/contents/usage-limit" > "$T/fail"
limit wait 7 "Adam's review" failed
expect_status 1
expect_written "limited=true"
expect_output "could not be read from the sessions branch, so Adam's review did not start."

scenario "wait: stops, notifying nobody and marked limited with the run not queued, when the run cannot be queued"
github sessions
limit_is "$ahead"
rejects_pushes
limit wait 7 "a fix round"
expect_status 1
expect_output "run 900 could not be queued on the sessions branch: nothing starts a fix round again."
expect_written "limited=true"
expect_no_call "gh issue comment"

scenario "wait: stops when the pull request cannot be told, or when no run is named to rerun"
github sessions
limit_is "$ahead"
echo "issue comment" > "$T/fail"
limit wait 7 "a fix round"
expect_status 1
expect_output "#7 could not be notified that a fix round starts after it."
unset GITHUB_RUN_ID
limit wait 7 "a fix round"
expect_status 1
expect_output "GITHUB_RUN_ID names no run to rerun then, so a fix round cannot be queued."

scenario "AC1: a job the first model's limit holds starts on the second when AGENT_MODEL_FALLBACK names one"
github sessions
: > "$T/env"
export GITHUB_ENV="$T/env" AGENT_MODEL=claude-fable-5-2 AGENT_MODEL_FALLBACK=claude-opus-5-5 MODEL=claude-fable-5-2
limit set "$ahead"
expect_limit "$ahead claude-fable-5-2"
unset MODEL
limit wait 7 "a fix round"
expect_status 0
expect_silent
expect_written ""
limit check
expect_status 0
expect_silent
[ ! -s "$T/env" ] || fail "expected no model to be given before the run is known to start, got: $(cat "$T/env")"
[ ! -s "$T/posted" ] || fail "expected nobody to be told before the run is known to start"
limit start 7 "a fix round"
expect_status 0
expect_output "a fix round runs on claude-opus-5-5, the second model"
expect_posted "#7: Nothing to do: a fix round runs on \`claude-opus-5-5\`, the second model, because the Claude usage limit of \`claude-fable-5-2\` is reached until $ahead_in_words."
[ "$(cat "$T/env")" = "MODEL=claude-opus-5-5" ] || fail "expected the job's agents to be given claude-opus-5-5, got: $(cat "$T/env")"
expect_limit "$ahead claude-fable-5-2"
: > "$T/env"
: > "$T/posted"
limit start "" "the retro"
expect_status 0
expect_silent
[ ! -s "$T/posted" ] || fail "expected nobody to be told when no number is given"
[ "$(cat "$T/env")" = "MODEL=claude-opus-5-5" ] || fail "expected the retro's agents to be given claude-opus-5-5, got: $(cat "$T/env")"
unset AGENT_MODEL AGENT_MODEL_FALLBACK GITHUB_ENV

# unset_default <workflow> <name>: what the workflow's env gives <name> in a repository that sets no variable.
unset_default() { sed -n "s/^  $2: \${{ vars\.$2 || '\(.*\)' }}$/\1/p" "$1"; }

for file in $(grep -l '^  AGENT_MODEL_FALLBACK:' "$root"/.tinyfactory/workflows/*.yml); do
  scenario "in a repository that sets no variable, a job of ${file##*/} starts on the second model while the first's limit holds"
  github sessions
  : > "$T/env"
  AGENT_MODEL=$(unset_default "$file" AGENT_MODEL) AGENT_MODEL_FALLBACK=$(unset_default "$file" AGENT_MODEL_FALLBACK)
  export GITHUB_ENV="$T/env" AGENT_MODEL AGENT_MODEL_FALLBACK
  limit_is "$ahead $AGENT_MODEL"
  limit wait 7 "a fix round"
  expect_status 0
  expect_written ""
  limit start 7 "a fix round"
  expect_status 0
  [ "$(cat "$T/env")" = "MODEL=claude-fable-5-2" ] || fail "expected the agents of ${file##*/} to be given claude-fable-5-2, got: $(cat "$T/env")"
  expect_posted "#7: Nothing to do: a fix round runs on \`claude-fable-5-2\`, the second model, because the Claude usage limit of \`claude-opus-5-5\` is reached"
done
unset AGENT_MODEL AGENT_MODEL_FALLBACK GITHUB_ENV

scenario "a second model that is the first is none: the limit is of every model, and the job is limited as with no second model"
github sessions
: > "$T/env"
export GITHUB_ENV="$T/env" AGENT_MODEL=claude-opus-5-5 AGENT_MODEL_FALLBACK=claude-opus-5-5 MODEL=claude-opus-5-5
limit set "$ahead"
expect_limit "$ahead"
unset MODEL
limit wait 7 "a fix round"
expect_status 0
expect_written "limited=true"$'\n'"queued=true"
expect_posted "The limit covers the whole account, so no agent starts before then."
[ ! -s "$T/env" ] || fail "expected no model to be given to a job that is limited, got: $(cat "$T/env")"
unset AGENT_MODEL AGENT_MODEL_FALLBACK GITHUB_ENV

scenario "start: notifies nobody when the job runs on the first model, or is limited"
github sessions
export AGENT_MODEL=claude-fable-5-2 AGENT_MODEL_FALLBACK=claude-opus-5-5
limit start 7 "a fix round"
expect_status 0
expect_silent
limit_is "$ahead"
limit start 7 "a fix round"
expect_status 0
expect_silent
expect_no_call "gh issue comment"
limit start x "a fix round"
expect_status 1
expect_output "Usage: usage-limit.sh"
unset AGENT_MODEL AGENT_MODEL_FALLBACK

scenario "a build and the queue each start on the second model while the first's limit holds"
github sessions
export AGENT_MODEL=claude-fable-5-2 AGENT_MODEL_FALLBACK=claude-opus-5-5 GITHUB_ENV="$T/env"
limit_is "$ahead claude-fable-5-2"
: > "$T/env"
run "$scripts/start-build.sh" 12
expect_status 0
expect_written "start=true"
[ "$(cat "$T/env")" = "MODEL=claude-opus-5-5" ] || fail "expected the build's agents to be given claude-opus-5-5, got: $(cat "$T/env")"
expect_posted "#12: Nothing to do: its build runs on \`claude-opus-5-5\`, the second model"
# As after a session on the first model, in flag-unfinished.sh: the waiting tickets still start, on the second one.
export MODEL=claude-fable-5-2
: > "$T/env"
echo '[{"number":30}]' > "$T/ready"
run "$scripts/start-waiting.sh"
expect_status 0
expect_call "gh workflow run implement.yml -f issue=30"
[ ! -s "$T/env" ] || fail "expected the job's own model to stay as it was, got: $(cat "$T/env")"
# As in claude.yml, whose job names the first model but no second one: the builds still start, on the second.
unset AGENT_MODEL_FALLBACK MODEL
: > "$T/calls"
run "$scripts/start-waiting.sh"
expect_status 0
expect_call "gh workflow run implement.yml -f issue=30"
unset AGENT_MODEL GITHUB_ENV

scenario "AC1: a job the first model's limit holds is limited as before when AGENT_MODEL_FALLBACK names no second model"
github sessions
: > "$T/env"
export GITHUB_ENV="$T/env" AGENT_MODEL=claude-fable-5-2 MODEL=claude-fable-5-2
limit set "$ahead"
expect_limit "$ahead"
unset MODEL
limit wait 7 "a fix round"
expect_status 0
expect_output "the Claude usage limit is reached until $ahead_in_words: a fix round starts after it"
expect_written "limited=true"$'\n'"queued=true"
[ ! -s "$T/env" ] || fail "expected no model to be given to a job that is limited, got: $(cat "$T/env")"
limit check 12 "its build"
expect_output "$ahead_in_words"
unset AGENT_MODEL GITHUB_ENV

scenario "set: with no model named for the job, the limit is of every model"
github sessions
export AGENT_MODEL_FALLBACK=claude-opus-5-5
limit set "$ahead"
expect_limit "$ahead"
unset AGENT_MODEL_FALLBACK

scenario "set: the second model's limit, while the first's is ahead, holds every model until the later reset"
github sessions
export AGENT_MODEL=claude-fable-5-2 AGENT_MODEL_FALLBACK=claude-opus-5-5 MODEL=claude-opus-5-5
limit_is "$ahead claude-fable-5-2" "run 44"
limit set 100000000000
expect_status 0
expect_limit "100000000000"$'\n'"run 44"
unset MODEL
limit check
expect_output "5138-11-16 09:46 UTC"
unset AGENT_MODEL AGENT_MODEL_FALLBACK MODEL

scenario "set: a limit on another model whose time has passed gives way to the new one"
github sessions
export AGENT_MODEL_FALLBACK=claude-opus-5-5 MODEL=claude-opus-5-5
limit_is "$passed claude-fable-5-2"
limit set "$ahead"
expect_limit "$ahead claude-opus-5-5"
unset AGENT_MODEL_FALLBACK MODEL

scenario "wait: after a session on the limited model the run is queued, and one on the other model is not limited"
github sessions
export AGENT_MODEL=claude-fable-5-2 AGENT_MODEL_FALLBACK=claude-opus-5-5 MODEL=claude-fable-5-2
limit_is "$ahead claude-fable-5-2"
limit wait 7 "a new fix round"
expect_status 0
expect_output "a new fix round starts after it"
expect_limit "$ahead claude-fable-5-2"$'\n'"run 900"
expect_posted "The limit applies to \`claude-fable-5-2\`, which this run began on, and the runs that begin meanwhile run on the second model."
export MODEL=claude-opus-5-5
: > "$T/outputs"
limit wait 7 "a new fix round"
expect_status 0
expect_silent
expect_written ""
unset AGENT_MODEL AGENT_MODEL_FALLBACK MODEL

scenario "check: a limit on one model leaves a job that runs no agent free to start the waiting tickets"
github sessions
limit_is "$ahead claude-fable-5-2"
limit check
expect_status 0
expect_silent

scenario "start: stops when the pull request cannot be notified that the run is on the second model"
github sessions
export AGENT_MODEL=claude-fable-5-2 AGENT_MODEL_FALLBACK=claude-opus-5-5
limit_is "$ahead claude-fable-5-2"
echo "issue comment" > "$T/fail"
limit start 7 "a fix round"
expect_status 1
expect_output "a fix round runs on claude-opus-5-5, and #7 could not be notified."
unset AGENT_MODEL AGENT_MODEL_FALLBACK

# limit_ended [resets]: the saved result of a session the usage limit ended, which names that reset time, or none.
limit_ended() {
  printf '[{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s}},{"type":"result","subtype":"success","is_error":true,"terminal_reason":"api_error","api_error_status":429,"api_error":"usage_limit_reached","session_id":"c22ab626"}]\n' "${1:-null}" > "$T/session.json"
}

scenario "ended: a session the usage limit ended records the reset time, queues the run and comments on its ticket"
github sessions
limit_ended "$ahead"
limit ended "$T/session.json" 31 "Peta's run on this idea"
expect_status 0
expect_output "the Claude usage limit is reached until $ahead_in_words: Peta's run on this idea starts after it"
expect_written "limited=true"$'\n'"queued=true"
expect_limit "$ahead"$'\n'"run 900"
expect_posted "#31: Nothing to do: Peta's run on this idea starts after the Claude usage limit resets on $ahead_in_words."

scenario "ended: a run with no ticket is queued and notifies nobody"
github sessions
limit_ended "$ahead"
limit ended "$T/session.json" "" "the retro"
expect_status 0
expect_written "limited=true"$'\n'"queued=true"
expect_limit "$ahead"$'\n'"run 900"
expect_no_call "gh issue comment"

scenario "ended: a session that ended any other way, left no result, or names no reset time holds nothing"
github sessions
echo '[{"type":"result","subtype":"success","is_error":false,"terminal_reason":"completed","session_id":"c22ab626"}]' > "$T/session.json"
limit ended "$T/session.json" 31 "Peta's run on this idea"
expect_status 0
limit ended "$T/none.json" 31 "Peta's run on this idea"
expect_status 0
limit ended "" 31 "Peta's run on this idea"
expect_status 0
limit_ended
limit ended "$T/session.json" 31 "Peta's run on this idea"
expect_status 0
expect_silent
expect_written ""
expect_limit ""
expect_no_call "gh issue comment"

scenario "ended: stops, marked nowhere as held, when the reset time cannot be written"
github sessions
limit_ended "$ahead"
rejects_pushes
limit ended "$T/session.json" 31 "Peta's run on this idea"
expect_status 1
expect_output "that could not be written to the sessions branch, so nothing holds the other agents until then."
expect_written ""
expect_no_call "gh issue comment"

scenario "ended: stops when the ticket cannot be told, the limit kept, and when it is not notified what ended"
github sessions
limit_ended "$ahead"
echo "issue comment" > "$T/fail"
limit ended "$T/session.json" 31 "Peta's run on this idea"
expect_status 1
expect_output "#31 could not be notified that Peta's run on this idea starts after it."
expect_limit "$ahead"$'\n'"run 900"
limit ended "$T/session.json" 31
expect_status 1
expect_output "Usage: usage-limit.sh"

scenario "resume: with no limit recorded it prints nothing, and by hand it says so"
github sessions
limit resume
expect_status 0
expect_silent
limit resume now
expect_status 0
expect_output "No usage limit is recorded: no agent is limited, and nothing was started again."
expect_no_call "gh run rerun"
expect_no_call "labels=ready"

scenario "resume: before the reset time it starts nothing and leaves the limit"
github sessions
limit_is "$ahead" "run 44"
echo '[{"number":30}]' > "$T/ready"
limit resume
expect_status 0
expect_output "The Claude usage limit is reached until $ahead_in_words: nothing was started again."
expect_limit "$ahead"$'\n'"run 44"
expect_no_call "gh run rerun"
expect_no_call "gh workflow run"

scenario "resume: once the time has passed it removes the limit, reruns each run as it waited, and starts the waiting tickets"
github sessions
limit_is "$passed" "run 44" "failed 45"
echo '[{"number":30}]' > "$T/ready"
limit resume
expect_status 0
expect_limit ""
expect_call "gh run rerun 44"
expect_no_call "gh run rerun 44 --failed"
expect_call "gh run rerun 45 --failed"
expect_call "gh workflow run implement.yml -f issue=30"
expect_output "The Claude usage limit is cleared."
pushed_files | grep -qx "pr-7/adam.json" || fail "expected the transcripts to still be on the branch"

scenario "resume: five builds the usage limit interrupted, each with a draft and ready, all start again, and a sixth is told why it waits"
github sessions
limit_is "$passed"
echo '[{"number":35},{"number":34},{"number":33},{"number":32},{"number":31},{"number":30}]' > "$T/ready"
for ticket in 30 31 32 33 34 35; do
  echo "{\"number\":$((ticket + 100)),\"headRefName\":\"feat/$ticket-a-ticket\",\"author\":{\"login\":\"app/claude\"},\"labels\":[],\"isDraft\":true}"
done | jq -cs . > "$T/pulls"
limit resume
expect_status 0
expect_output "The Claude usage limit is cleared."
for ticket in 30 31 32 33 34; do
  expect_call "gh workflow run implement.yml -f issue=$ticket"
done
expect_no_call "issue=35"
expect_posted "#35: <!-- factory:no-place -->Waiting: 5 tickets are being built or checked, and that is the most the factory allows at once."
expect_posted "- #34 (being built)"
expect_posted "the build that was interrupted starts again when one of them has merged, been closed or been flagged for a person."

scenario "resume now: lifts a hold whose time is ahead, for an owner who lifted the limit early"
github sessions
limit_is "$ahead" "run 44"
echo '[{"number":30}]' > "$T/ready"
limit resume now
expect_status 0
expect_limit ""
expect_call "gh run rerun 44"
expect_call "gh workflow run implement.yml -f issue=30"

scenario "resume: starts nothing when the limit cannot be read or removed"
github sessions
limit_is "$passed" "run 44"
rejects_pushes
limit resume
expect_status 1
expect_output "The Claude usage limit could not be removed from the sessions branch, so nothing was started again."
expect_no_call "gh run rerun"
echo "api repos/{owner}/{repo}/contents/usage-limit" > "$T/fail"
limit resume
expect_status 1
expect_output "could not be read from the sessions branch, so nothing was started again."

scenario "resume: a run GitHub does not rerun is named, the others are still run, and it fails"
github sessions
limit_is "$passed" "run 44" "failed 45"
echo '[{"number":30}]' > "$T/ready"
echo "run rerun 44" > "$T/fail"
limit resume
expect_status 1
expect_output "Run 44 waited for the Claude usage limit, and GitHub did not rerun it: start what it was for by hand."
expect_call "gh run rerun 45 --failed"
expect_call "gh workflow run implement.yml -f issue=30"
expect_limit ""

scenario "resume: fails when the waiting tickets could not be started"
github sessions
limit_is "$passed"
echo "api repos/{owner}/{repo}/issues?state=open&labels=ready" > "$T/fail"
limit resume
expect_status 1
expect_output "The tickets that wait with ready were not all started; each is started when a slot next frees."
