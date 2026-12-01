#!/usr/bin/env bash
# Stops every agent while the Claude usage limit applies to its model, or starts it on a second one.
# Usage: usage-limit.sh check                         prints when the limit resets, or nothing when an agent may
#                                                    start
#        usage-limit.sh set <resets>                records <resets>, a Unix time from a session's result, as the
#                                                    reset of the model in MODEL when AGENT_MODEL_FALLBACK names a
#                                                    second model, or of every model otherwise; prints it in words
#        usage-limit.sh wait <number> <what> [failed]
#                                                    as the first step of an agent's run: when the limit is reached, it
#                                                    queues the run, comments on issue or pull request <number>
#                                                    (none when empty) when <what> starts, prints one sentence and
#                                                    writes limited=true to GITHUB_OUTPUT, and queued=true once the run
#                                                    is queued. With `failed` it then exits 1: only the failed
#                                                    jobs of that run are rerun. In a later step, with MODEL
#                                                    set, it holds the run only while MODEL is limited.
#        usage-limit.sh start <number> <what>        once a job's first step knows its run starts: writes
#                                                    MODEL=<the model its agents run on> to GITHUB_ENV, and when
#                                                    that is the second model, comments on issue or pull request <number>
#                                                    (none when empty)
#        usage-limit.sh ended <execution-file> <number> <what>
#                                                    after an agent's session: when its saved result says the usage
#                                                    limit ended it, does `set` with the reset time the result
#                                                    gives, then `wait`; any other ending does nothing.
#        usage-limit.sh resume [now]                 once the limit has reset, or at once with `now`: removes the
#                                                    hold, reruns each run that waited and starts the tickets
#                                                    that wait with `ready`. Prints nothing when no limit is recorded.
#        AGENT_MODEL names the model an agent runs on and AGENT_MODEL_FALLBACK the second one, in a job that runs
#        one; with neither, a limit on one model holds no job. A second model equal to the first counts as none.
#        Needs GH_TOKEN and GITHUB_REPOSITORY (contents: read; hold, wait, ended and resume: contents write; wait
#        and ended: issues or pull-requests write; resume: actions write, and what start-waiting.sh needs).
#        A call that fails stops it with a message and exit 1.
set -euo pipefail

usage="Usage: usage-limit.sh check | start <number> <what> | set <resets> | wait <number> <what> [failed] | ended <execution-file> <number> <what> | resume [now]"
script_dir="$(cd "$(dirname "$0")" && pwd)"
die() { echo "$1" >&2; exit 1; }
[ "${AGENT_MODEL_FALLBACK:-}" != "${AGENT_MODEL:-}" ] || AGENT_MODEL_FALLBACK=""

# The limit is the file `usage-limit` on the sessions branch: the reset time and the model it applies to (none for every
# model), then a line for each run that waits. The workflow's token can write that branch, but no variable.
record() {
  local response
  if response=$(gh api "repos/{owner}/{repo}/contents/usage-limit?ref=sessions" -H "Accept: application/vnd.github.raw" 2>&1); then
    printf '%s\n' "$response"
  # A 404, for no file or no branch yet, means no limit; any other error fails.
  elif [[ "$response" != *"HTTP 404"* ]]; then
    echo "$response" >&2
    return 1
  fi
}

# resets <record>: the time on its first line, or 0.
resets() {
  local at
  at=$(sed -n '1{s/ .*//;p;}' <<<"$1")
  [[ "$at" =~ ^[0-9]{1,12}$ ]] || at=0
  echo "$at"
}
# model_of <record>: the model its first line names, or nothing for every model.
model_of() {
  local model
  model=$(sed -n '1s/^[^ ]* *//p' <<<"$1")
  [[ "$model" =~ ^[A-Za-z0-9._:/-]+$ ]] || model=""
  echo "$model"
}
in_words() { jq -rn --argjson at "$1" '$at | strftime("%Y-%m-%d %H:%M UTC")'; }

# gate: sets $when to the reset time in words while the limit applies to this job, else to nothing; $model to the model
# the job's agents run on; and $limited_model to the model the limit applies to. MODEL set means an agent of the job has run
# on it, so only a limit on that model holds the job, even while the second model is free: GitHub reruns a run only
# once it has ended.
gate() {
  local record
  record=$(record) || return 1
  resets_at=$(resets "$record"); limited_model=$(model_of "$record")
  when=""; model="${MODEL:-${AGENT_MODEL:-}}"
  [ "$(date +%s)" -lt "$resets_at" ] || return 0
  if [ -n "$limited_model" ] && [ "$model" != "$limited_model" ]; then
    # A limit on one model leaves the second free: it holds no job on another model, nor one that runs no agent.
    return 0
  elif [ -n "$limited_model" ] && [ -z "${MODEL:-}" ] && [ -n "${AGENT_MODEL_FALLBACK:-}" ] \
      && [ "$AGENT_MODEL_FALLBACK" != "$limited_model" ]; then
    # A job that has not begun on the limited model begins on the second one.
    model=$AGENT_MODEL_FALLBACK
  else
    when=$(in_words "$resets_at")
  fi
}

. "$script_dir/sessions-branch.sh"

# push_to_sessions runs these in each fresh clone of the branch, so a push that loses a race reapplies them to the winner's file.
# set_time <clone>: writes the later of $at and the file's time, with the model in $limited, above the lines of the waiting runs.
# A hold still in force for another model, or for every model, makes it hold every model.
set_time() {
  local file="$1/usage-limit" before=0 named="" rest="" what="$limited"
  if [ -f "$file" ]; then
    before=$(resets "$(cat "$file")")
    named=$(model_of "$(cat "$file")")
    rest=$(sed 1d "$file")
  fi
  [ "$(date +%s)" -ge "$before" ] || [ "$named" = "$what" ] || what=""
  [ "$before" -le "$at" ] || at=$before
  printf '%s\n' "$at${what:+ $what}" ${rest:+"$rest"} > "$file"
}
# add_run <clone>: $line once, under the time.
add_run() {
  local file="$1/usage-limit"
  [ -f "$file" ] || echo 0 > "$file"
  grep -qxF "$line" "$file" || printf '%s\n' "$line" >> "$file"
}
clear_limit() { rm -f "$1/usage-limit"; }

case "${1:-}" in
  check)
    gate || die "Whether the Claude usage limit is reached could not be read from the sessions branch."
    [ -z "$when" ] || echo "$when"
    ;;
  start)
    number="${2:-}"; what="${3:-}"
    [[ "$number" =~ ^[0-9]*$ ]] && [ -n "$what" ] || die "$usage"
    gate || die "Which model $what runs on could not be read from the sessions branch, so its agents run on the first."
    [ -z "$when" ] && [ -n "$model" ] && [ -z "${MODEL:-}" ] || exit 0
    echo "MODEL=$model" >> "${GITHUB_ENV:-/dev/null}"
    [ "$model" != "${AGENT_MODEL:-}" ] && [ -n "$number" ] || exit 0
    gh issue comment "$number" --body "Nothing to do: $what runs on \`$model\`, the second model, because the Claude usage limit of \`$limited_model\` is reached until $(in_words "$resets_at")." >/dev/null \
      || die "$what runs on $model, and #$number could not be notified."
    echo "$what runs on $model, the second model"
    ;;
  set)
    at="${2:-}"
    [[ "$at" =~ ^[0-9]{1,12}$ ]] || die "$usage"
    # Another model can run only when a second model is set, so only then does the limit apply to one model only.
    limited=""
    [ -z "${AGENT_MODEL_FALLBACK:-}" ] || [[ ! "${MODEL:-}" =~ ^[A-Za-z0-9._:/-]+$ ]] || limited=$MODEL
    push_to_sessions "usage limit: no agent ${limited:+on $limited }starts until $(in_words "$at")" set_time \
      || die "The Claude usage limit resets on $(in_words "$at"), and that could not be written to the sessions branch, so nothing holds the other agents until then."
    in_words "$at"
    ;;
  wait)
    number="${2:-}"; what="${3:-}"; rerun="${4:-}"
    [[ "$number" =~ ^[0-9]*$ ]] || die "$usage"
    [ -n "$what" ] || die "$usage"
    [ -z "$rerun" ] || [ "$rerun" = failed ] || die "$usage"
    # Written before anything can fail: a review job that fails here must start no fix round.
    gate || {
      echo "limited=true" >> "${GITHUB_OUTPUT:-/dev/null}"
      die "Whether the Claude usage limit is reached could not be read from the sessions branch, so $what did not start."
    }
    [ -n "$when" ] || exit 0
    echo "limited=true" >> "${GITHUB_OUTPUT:-/dev/null}"
    [[ "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ ]] \
      || die "The Claude usage limit is reached until $when, and GITHUB_RUN_ID names no run to rerun then, so $what cannot be queued."
    line="${rerun:-run} $GITHUB_RUN_ID"
    push_to_sessions "usage limit: run $GITHUB_RUN_ID waits" add_run \
      || die "The Claude usage limit is reached until $when, and run $GITHUB_RUN_ID could not be queued on the sessions branch: nothing starts $what again."
    echo "queued=true" >> "${GITHUB_OUTPUT:-/dev/null}"
    why="The limit covers the whole account, so no agent starts before then."
    [ -z "$limited_model" ] || [ -z "${AGENT_MODEL_FALLBACK:-}" ] || why="The limit applies to \`$limited_model\`, which this run began on, and the runs that begin meanwhile run on the second model."
    resume_page=$("$script_dir/workflow-page.sh" resume.yml)
    # The first line says what a person must do.
    [ -z "$number" ] || gh issue comment "$number" --body "Nothing to do: $what starts after the Claude usage limit resets on $when.

$why If the limit was lifted sooner, start everything that waits at once on $resume_page." >/dev/null \
      || die "The Claude usage limit is reached until $when, and #$number could not be notified that $what starts after it."
    echo "the Claude usage limit is reached until $when: $what starts after it"
    [ -z "$rerun" ] || exit 1
    ;;
  ended)
    [ -n "${4:-}" ] || die "$usage"
    # Only a result that names the reset time is acted on: with none, nothing says when to start again.
    resets=$("$script_dir/session-outcome.sh" "${2:-}" | sed -n 's/^resets=//p')
    [ -n "$resets" ] || exit 0
    "$0" set "$resets" >/dev/null || exit 1
    exec "$0" wait "${3:-}" "$4"
    ;;
  resume)
    now="${2:-}"
    [ -z "$now" ] || [ "$now" = now ] || die "$usage"
    record=$(record) || die "Whether the Claude usage limit is reached could not be read from the sessions branch, so nothing was started again."
    if [ -z "$record" ]; then
      [ -z "$now" ] || echo "No usage limit is recorded: no agent is limited, and nothing was started again."
      exit 0
    fi
    at=$(resets "$record")
    if [ -z "$now" ] && [ "$(date +%s)" -lt "$at" ]; then
      echo "The Claude usage limit is reached until $(in_words "$at"): nothing was started again."
      exit 0
    fi
    # Removed first: a run started while the limit stands would be limited again.
    push_to_sessions "usage limit: the limit is cleared" clear_limit \
      || die "The Claude usage limit could not be removed from the sessions branch, so nothing was started again."
    echo "The Claude usage limit is cleared."
    status=0
    while read -r kind run; do
      [[ "$run" =~ ^[0-9]+$ ]] || continue
      # Not retried: a call that failed may still have started the run.
      only=()
      [ "$kind" != failed ] || only=(--failed)
      if gh run rerun "$run" ${only[@]+"${only[@]}"} >/dev/null </dev/null; then
        echo "rerunning: run $run"
      else
        echo "Run $run waited for the Claude usage limit, and GitHub did not rerun it: start what it was for by hand." >&2
        status=1
      fi
    done < <(sed 1d <<<"$record")
    "$script_dir/start-waiting.sh" || {
      echo "The tickets that wait with ready were not all started; each is started when a slot next frees." >&2
      status=1
    }
    exit "$status"
    ;;
  *) die "$usage" ;;
esac
