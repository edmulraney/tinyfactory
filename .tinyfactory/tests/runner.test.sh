#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/runner.sh, and for the workflow lines that send a job to the runners it registers.
. "$(dirname "$0")/helpers.sh"

# github: the private repository owner/myapp, which lists the runners in $T/runners; $T/private holds what GitHub says of it.
# With $T/signal-again, the script is sent a second signal while it stops. Calls that fail: every call once $T/offline
# is there, the reads of whether it is private that $T/unread lists by their order, the first request for a token with
# $T/no-token-once, every write of the heartbeat with $T/no-heartbeat, and the removal of each runner whose id
# $T/rejected lists. With $T/runners-once-docker-ends, Docker ends once the heartbeat is first written, and GitHub then
# lists the runners that file holds.
github() {
  echo true > "$T/private"
  echo '[]' > "$T/runners"
  : > "$T/unread"; : > "$T/rejected"
  stub gh '
    [ ! -e "$T/offline" ] || { echo "error connecting to api.github.com" >&2; exit 1; }
    case "$*" in
      "repo view --json nameWithOwner --jq .nameWithOwner") echo owner/myapp ;;
      "api repos/owner/myapp --jq .private")
        ! grep -qxF "$(grep -cxF "gh $*" "$T/calls")" "$T/unread" || { echo "gh: HTTP 502" >&2; exit 1; }
        json "{\"private\":$(cat "$T/private")}" "$@" ;;
      "api --method POST repos/owner/myapp/actions/runners/registration-token --jq .token")
        [ ! -e "$T/no-token-once" ] || { rm "$T/no-token-once"; echo "gh: HTTP 502" >&2; exit 1; }
        echo secret-token ;;
      "variable set AGENT_RUNNER --repo owner/myapp --body agent-runner") ;;
      "variable set AGENT_RUNNER_SEEN --repo owner/myapp --body "*)
        [[ "$7" =~ ^[0-9]{10}$ ]] || { echo "not a time: $7" >&2; exit 1; }
        [ ! -e "$T/no-heartbeat" ] || { echo "gh: HTTP 502" >&2; exit 1; }
        if [ -e "$T/runners-once-docker-ends" ]; then touch "$T/docker-stopped"; mv "$T/runners-once-docker-ends" "$T/runners"; fi ;;
      "variable delete AGENT_RUNNER_SEEN --repo owner/myapp") ;;
      "variable delete AGENT_RUNNER --repo owner/myapp") [ ! -e "$T/signal-again" ] || kill -TERM "$PPID" ;;
      "api repos/owner/myapp/actions/runners --paginate --jq "*) json "{\"runners\":$(cat "$T/runners")}" "$@" ;;
      "api --method DELETE repos/owner/myapp/actions/runners/"*)
        ! grep -qxF "${4##*/}" "$T/rejected" || { echo "gh: HTTP 422" >&2; exit 1; } ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
}
# a_runner <id> <name> <status> [label]: a runner as GitHub lists it.
a_runner() { echo "{\"id\":$1,\"name\":\"$2\",\"status\":\"$3\",\"labels\":[{\"name\":\"self-hosted\"},{\"name\":\"${4:-agent-runner}\"}]}"; }
# machine <count> [checks]: a machine named mac with Docker running, whose every runner waits for a job until its
# container is killed. Once <count> runners have started, the script's sleep of 60 seconds returns [checks] times, none
# unless given, and then stops the script as `kill` does, with GitHub out of reach from then on with $T/offline-when-stopped.
# With $T/public-after-a-job, a runner's job ends at once and leaves the repository public. With $T/no-firewall,
# Docker cannot set a container's firewall.
machine() {
  echo "$1" > "$T/count"
  echo "${2:-0}" > "$T/checks"
  : > "$T/containers"
  stub hostname 'echo mac'
  stub docker '
    case "$1" in
      info) [ ! -e "$T/docker-stopped" ] ;;
      build) [ -f "${@: -1}/Dockerfile" ] || { echo "no Dockerfile in ${@: -1}" >&2; exit 1; } ;;
      run)
        if [ "$*" = "run --rm --cap-add NET_ADMIN --user root tinyfactory-runner firewall true" ]; then
          [ ! -e "$T/no-firewall" ] || { echo "iptables: Permission denied (you must be root)" >&2; exit 4; }
          exit 0
        fi
        printf "%s\n" "${RUNNER_TOKEN:-}" >> "$T/tokens"
        if [ -e "$T/public-after-a-job" ]; then echo false > "$T/private"; exit 0; fi
        echo "container-${@: -2:1}" >> "$T/containers"
        for _ in $(seq 300); do [ ! -e "$T/killed" ] || exit 137; PATH=${PATH#*:} sleep 0.1; done ;;
      ps) [ "$*" = "ps --quiet --filter label=tinyfactory-runner=owner/myapp" ] && sort "$T/containers" ;;
      kill) touch "$T/killed" ;;
      *) echo "unexpected call: docker $*" >&2; exit 1 ;;
    esac'
  stub sleep '
    [ "$1" = 60 ] || exit 0
    for _ in $(seq 300); do
      [ "$(grep -c "^docker run --rm --label " "$T/calls")" -lt "$(cat "$T/count")" ] || break
      PATH=${PATH#*:} sleep 0.1
    done
    [ "$(grep -c "^sleep 60" "$T/calls")" -gt "$(cat "$T/checks")" ] || exit 0
    [ ! -e "$T/offline-when-stopped" ] || touch "$T/offline"
    kill -TERM "$PPID"'
}

scenario "a public repository is rejected: no runner is registered, no container starts and the variable is not set"
github; machine 2
echo false > "$T/private"
run "$scripts/runner.sh"
expect_status 1
expect_output "owner/myapp is not private, so no runner was started: a stranger's pull request could run on this machine."
expect_no_call "docker"
expect_no_call "registration-token"
expect_no_call "gh variable"

scenario "whether the repository is private cannot be read: it is rejected as a public one is"
github; machine 2
stub gh 'case "$*" in "repo view "*) echo owner/myapp ;; *) echo "gh: HTTP 502" >&2; exit 1 ;; esac'
run "$scripts/runner.sh"
expect_status 1
expect_output "owner/myapp is not private"
expect_no_call "docker"
expect_no_call "registration-token"
expect_no_call "gh variable"

scenario "Docker is not running: it says so and stops before it registers a runner"
github; machine 2
touch "$T/docker-stopped"
run "$scripts/runner.sh"
expect_status 1
expect_output "Docker is not running. Start it, then run this again."
expect_no_call "docker build"
expect_no_call "docker run"
expect_no_call "registration-token"
expect_no_call "gh variable"

scenario "a count that is not a whole number above zero, an unknown command, and logs or shell with no runner's number print the usage before GitHub is asked anything"
github; machine 2
for arguments in 0 two 1.5 -1 restart logs shell "logs one"; do
  # shellcheck disable=SC2086
  run "$scripts/runner.sh" $arguments
  expect_status 2
  expect_output "Usage: pnpm runner [count]"
done
[ ! -s "$T/calls" ] || fail "expected no outside call"

scenario "each runner takes one job behind the firewall, in a container given the token in its environment and nothing of the machine"
github; machine 2
run "$scripts/runner.sh"
expect_status 0
expect_call "gh variable set AGENT_RUNNER --repo owner/myapp --body agent-runner"
expect_calls 2 "docker run --rm --label tinyfactory-runner=owner/myapp --env RUNNER_TOKEN --cap-add NET_ADMIN --user root tinyfactory-runner firewall bash -c "
expect_no_output "Docker here cannot"
for name in mac-1 mac-2; do
  expect_call "--ephemeral --replace --unattended --disableupdate >/dev/null && unset RUNNER_TOKEN && exec ./run.sh https://github.com/owner/myapp $name agent-runner"
done
[ "$(cat "$T/tokens")" = "secret-token"$'\n'"secret-token" ] || fail "expected each container to be given the token in its environment, got: $(cat "$T/tokens")"
expect_no_call "secret-token"
for option in " -v" "--volume" "--mount" "--privileged" "--network" "--pid"; do
  expect_no_call "$option"
done

scenario "Docker that cannot set the firewall: it says so as it starts, and each runner runs as before without it"
github; machine 2
touch "$T/no-firewall"
run "$scripts/runner.sh"
expect_status 0
expect_output "iptables: Permission denied (you must be root)"
expect_output "Docker here cannot shut a runner's container out of private addresses and this machine, so an agent job can reach both."
[[ "$out" == *"Docker here cannot"*"take the agent jobs of owner/myapp"* ]] || fail "expected it to say so before its runners take jobs"
expect_calls 2 "docker run --rm --label tinyfactory-runner=owner/myapp --env RUNNER_TOKEN tinyfactory-runner bash -c "
expect_no_call "--cap-add NET_ADMIN --user root tinyfactory-runner firewall bash"

scenario "stopped, it deletes the variable, kills its containers and removes its own runners, and no other machine's"
github; machine 2
echo "[$(a_runner 11 mac-1 online),$(a_runner 12 mac-2 offline),$(a_runner 21 mac-mini-1 offline),$(a_runner 31 build-box online self-hosted)]" > "$T/runners"
run "$scripts/runner.sh"
expect_status 0
expect_output "Stopping: agent jobs go back to GitHub's runner"
expect_call "gh variable delete AGENT_RUNNER --repo owner/myapp"
expect_call "docker kill container-mac-1 container-mac-2"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/11"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/12"
expect_calls 2 "gh api --method DELETE"
expect_calls 2 "registration-token"

scenario "a second signal while it stops, as pnpm sends after Ctrl-C, does not cut the stop short"
github; machine 1
echo "[$(a_runner 11 mac-1 online)]" > "$T/runners"
touch "$T/signal-again"
run "$scripts/runner.sh" 1
expect_status 0
expect_call "gh variable delete AGENT_RUNNER --repo owner/myapp"
expect_call "docker kill container-mac-1"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/11"

scenario "while one of its runners is online it writes the time each minute, and stopped it deletes it with AGENT_RUNNER"
github; machine 1 2
echo "[$(a_runner 11 mac-1 online)]" > "$T/runners"
run "$scripts/runner.sh" 1
expect_status 0
expect_calls 2 "gh variable set AGENT_RUNNER_SEEN --repo owner/myapp --body "
expect_no_output "heartbeat could not be written"
expect_call "gh variable delete AGENT_RUNNER_SEEN --repo owner/myapp"
expect_call "gh variable delete AGENT_RUNNER --repo owner/myapp"

scenario "a heartbeat GitHub fails to take neither stops the runners nor the next heartbeat"
github; machine 1 2
echo "[$(a_runner 11 mac-1 online)]" > "$T/runners"
touch "$T/no-heartbeat"
run "$scripts/runner.sh" 1
expect_status 0
expect_output "The heartbeat could not be written: agent jobs go to GitHub's runner once it is 3 minutes old."
expect_calls 2 "gh variable set AGENT_RUNNER_SEEN "
expect_call "gh variable set AGENT_RUNNER --repo owner/myapp --body agent-runner"
expect_no_output "no longer private"
expect_calls 1 "docker run --rm --label "

scenario "once Docker has ended, so that GitHub lists none of its runners online, it writes no further heartbeat"
github; machine 1 3
echo "[$(a_runner 11 mac-1 online),$(a_runner 21 imac-1 online)]" > "$T/runners"
echo "[$(a_runner 11 mac-1 offline),$(a_runner 21 imac-1 online)]" > "$T/runners-once-docker-ends"
run "$scripts/runner.sh" 1
expect_status 0
expect_calls 1 "gh variable set AGENT_RUNNER_SEEN "
expect_output "GitHub lists no runner of this machine online, so the heartbeat was not written"

scenario "stopped while another machine's runner is online, it leaves the variable and removes its own runners"
github; machine 1
echo "[$(a_runner 11 mac-1 online),$(a_runner 21 imac-1 online)]" > "$T/runners"
run "$scripts/runner.sh" 1
expect_status 0
expect_calls 1 "docker run --rm --label "
expect_no_call "gh variable delete"
expect_call "docker kill container-mac-1"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/11"
expect_calls 1 "gh api --method DELETE"

scenario "made public while a job runs: no runner is registered after that job, and it stops as it does when asked"
github; machine 1 20
echo "[$(a_runner 11 mac-1 offline)]" > "$T/runners"
touch "$T/public-after-a-job"
run "$scripts/runner.sh" 1
expect_status 1
expect_output "owner/myapp is no longer private"
expect_calls 1 "registration-token"
expect_call "gh variable delete AGENT_RUNNER --repo owner/myapp"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/11"

scenario "a token GitHub fails to give is asked for again, and the runner then registers"
github; machine 1
touch "$T/no-token-once"
run "$scripts/runner.sh" 1
expect_status 0
expect_calls 2 "registration-token"
expect_calls 1 "docker run --rm --label "

scenario "whether the repository is private cannot be read while it runs: it asks again, and neither a runner nor the script ends"
github; machine 1 1
printf '2\n4\n' > "$T/unread"
run "$scripts/runner.sh" 1
expect_status 0
expect_no_output "no longer private"
expect_calls 4 "gh api repos/owner/myapp --jq .private"
expect_calls 1 "docker run --rm --label "

scenario "GitHub cannot be reached when it stops: its containers are killed all the same, and it says the variable may be left"
github; machine 1
touch "$T/offline-when-stopped"
run "$scripts/runner.sh" 1
expect_status 0
expect_call "docker kill container-mac-1"
expect_output "AGENT_RUNNER could not be deleted: agent jobs go to GitHub's runner once this machine's last heartbeat is 3 minutes old."

scenario "a runner GitHub fails to remove does not keep the next from being removed"
github; machine 2
echo "[$(a_runner 11 mac-1 offline),$(a_runner 12 mac-2 offline)]" > "$T/runners"
echo 11 > "$T/rejected"
run "$scripts/runner.sh"
expect_status 0
expect_output "gh: HTTP 422"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/12"

# job <workflow> <job>: the lines of one job of .tinyfactory/workflows/<workflow>.yml.
job() { awk -v job="  $2:" '$0 == job { on = 1; next } /^  [a-z0-9-]+:$/ { on = 0 } on' "$root/.tinyfactory/workflows/$1.yml"; }
# step <name>: the lines of the step of that name in the job on standard input.
step() { awk -v name="      - name: $1" '$0 == name { on = 1; print; next } /^      - / { on = 0 } on'; }
# condition: the `if:` of the job on standard input, on one line and out of any ${{ }}.
condition() {
  awk '/^    if:/ { c = $0; sub(/^    if: *(>-)? */, "", c); on = 1; next } on && /^      / { c = c (c == "" ? "" : " ") substr($0, 7); next } { on = 0 }
    END { sub(/^\$\{\{ */, "", c); sub(/ *\}\}$/, "", c); print c }'
}
# runs_on <workflow> <context>: the runner GitHub gives the agent job of <workflow>.yml, its `runs-on` worked out with
# the JSON <context> of needs, github and vars.
runs_on() { job "$1" "$1" | sed -n 's/^    runs-on: \${{ \(.*\) }}$/\1/p' | expression "$2"; }
# context <result of choose-runner> <its label> <private>: what GitHub gives runs-on, with AGENT_RUNNER set to mac-mini.
context() {
  jq -cn --arg result "$1" --arg label "$2" --argjson private "$3" \
    '{needs: {"choose-runner": {result: $result, outputs: {runner: $label}}}, github: {event: {repository: {private: $private}}},
      vars: {AGENT_RUNNER: "mac-mini"}}'
}

scenario "an agent job goes to the owner's runner only as a step on GitHub's runner chose it or was rejected, and only in a private repository"
private='github.event.repository.private && vars.AGENT_RUNNER'
# shellcheck disable=SC2016
label='AGENT_RUNNER: ${{ vars.AGENT_RUNNER }}'
# shellcheck disable=SC2016
seen='AGENT_RUNNER_SEEN: ${{ vars.AGENT_RUNNER_SEEN }}'
# shellcheck disable=SC2016
output='      runner: ${{ steps.runner.outputs.label }}'
home="        if: runner.environment == 'self-hosted'"
# The label e2e chose comes after the pull request's code ran, so review trusts it only when it is the variable's.
# shellcheck disable=SC2016
review='runs-on: ${{ (needs.e2e.outputs.runner == vars.AGENT_RUNNER && vars.AGENT_RUNNER) || '\''ubuntu-latest'\'' }}'
# shellcheck disable=SC2016
fallback='runs-on: ${{ needs.choose-runner.outputs.runner || (needs.choose-runner.result == '\''failure'\'' && github.event.repository.private && vars.AGENT_RUNNER) || '\''ubuntu-latest'\'' }}'
choose="Choose the owner's runner while its heartbeat is fresh, or GitHub's"
found=$(grep -h -v '^[[:space:]]*#' "$root"/.tinyfactory/workflows/*.yml | grep -F AGENT_RUNNER | sed 's/^ *//' \
  | awk -v private="$private" -v label="$label" -v seen="$seen" \
    -v review="$review" -v fallback="$fallback" '!($0 == label || $0 == seen || $0 == review || $0 == fallback || $0 == "if: " private || index($0, private " && (") == 1 || index($0, "if: " private " && (") == 1)' || true)
[ -z "$found" ] || fail "expected a workflow to read AGENT_RUNNER only to choose a runner, in a job or step that runs only in a private repository, got:
$found"
for workflow in implement fix retro ci; do
  if [ "$workflow" = ci ]; then chooser=e2e agent=review; else chooser=choose-runner agent=$workflow; fi
  [ "$(grep -c -F '.tinyfactory/scripts/agent-runner.sh' "$root/.tinyfactory/workflows/$workflow.yml")" = 1 ] \
    || fail "expected $workflow.yml to run agent-runner.sh once"
  chosen=$(job "$workflow" "$chooser" | step "$choose")
  grep -qF '.tinyfactory/scripts/agent-runner.sh' <<<"$chosen" || fail "expected the job $chooser of $workflow.yml to choose the runner"
  if [ "$workflow" = ci ]; then
    grep -qxF "        if: $private" <<<"$chosen" || fail "expected the step of e2e that chooses the runner to run only in a private repository with AGENT_RUNNER set"
    # The heartbeat is aged as e2e starts, not after its tests, and before the pull request's code runs.
    first=$(job ci e2e | sed -n '/^    steps:$/,$p' | grep -m1 '^      - ')
    [ "$first" = "      - name: Note when the job started" ] || fail "expected e2e to note when it started in its first step, got: $first"
    # shellcheck disable=SC2016
    grep -qxF '          STARTED: ${{ steps.started.outputs.time }}' <<<"$chosen" && grep -qF 'agent-runner.sh "$STARTED"' <<<"$chosen" \
      || fail "expected the step of e2e that chooses the runner to take the heartbeat's age at the time e2e started"
    job ci review | grep -qxF -- "    $review" || fail "expected review of ci.yml to run where e2e chose: $review"
  else
    job "$workflow" "$chooser" | grep -qxF "    runs-on: ubuntu-latest" || fail "expected $chooser of $workflow.yml to run on GitHub's runner"
    job "$workflow" "$agent" | grep -qxF "    needs: $chooser" || fail "expected $agent of $workflow.yml to need $chooser"
    # Run only in a private repository with AGENT_RUNNER set, and then only when the agent job runs; skipped, it must not
    # skip the agent job with it.
    gate=$(job "$workflow" "$chooser" | condition)
    run_agent=$(job "$workflow" "$agent" | condition)
    [ "${gate#"$private"}" != "$gate" ] || fail "expected $chooser of $workflow.yml to run only in a private repository with AGENT_RUNNER set, got: $gate"
    [ "${run_agent#!cancelled()}" != "$run_agent" ] || fail "expected $agent of $workflow.yml to run when $chooser was skipped, got: $run_agent"
    [ "${gate#"$private"}" = "${run_agent#!cancelled()}" ] || fail "expected $chooser of $workflow.yml to run on the condition of $agent, got:
$gate
$run_agent"
    while IFS=, read -r result given in_private expected when; do
      got=$(runs_on "$workflow" "$(context "$result" "$given" "$in_private")")
      [ "$got" = "$expected" ] || fail "expected $agent of $workflow.yml to run on $expected when $when, got: $got"
    done <<'EOF'
success,mac-mini,true,mac-mini,choose-runner chose the owner's runner
success,,true,ubuntu-latest,choose-runner found the heartbeat stale
skipped,,false,ubuntu-latest,choose-runner was skipped in a public repository
failure,,true,mac-mini,GitHub rejected choose-runner in a private repository
failure,,false,ubuntu-latest,choose-runner failed in a public repository
EOF
  fi
  job "$workflow" "$chooser" | awk -v output="$output" 'index($0, output) == 1' | grep -q . || fail "expected $chooser of $workflow.yml to give the label it chose as its output runner"
  [ "$(job "$workflow" "$agent" | grep -c -x -F -- "$home")" = 1 ] || fail "expected $agent of $workflow.yml to give itself a home folder on a self-hosted runner: $home"
done

# watched: the machine mac, where Docker lists the containers of mac-1 and mac-2 for owner/myapp. GitHub lists the
# runners in $T/runners, the runs in progress in $T/runs, and the jobs of run 7 in $T/jobs, begun ten minutes ago.
watched() {
  busy() { a_runner "$1" "$2" "$3" | jq -c --argjson busy "$4" '.busy = $busy'; }
  echo "[$(busy 2 mac-2 online false),$(busy 1 mac-1 online true),$(busy 3 other-1 online true)]" > "$T/runners"
  echo '{"workflow_runs":[{"id":7,"name":"ci","display_title":"feat: export forecast as CSV"}]}' > "$T/runs"
  jq -n '{jobs: [
    {name: "review", workflow_name: "ci", status: "in_progress", runner_name: "mac-1", started_at: (now - 600 | todate),
     html_url: "https://github.com/owner/myapp/actions/runs/7/job/70"},
    {name: "checks", workflow_name: "ci", status: "in_progress", runner_name: "GitHub Actions 5", started_at: (now | todate), html_url: "x"},
    {name: "merge", workflow_name: "ci", status: "queued", runner_name: null, started_at: null, html_url: "x"}]}' > "$T/jobs"
  stub gh 'case "$*" in
    "repo view --json nameWithOwner --jq .nameWithOwner") echo owner/myapp ;;
    "api repos/owner/myapp/actions/runners --paginate --jq "*) json "{\"runners\":$(cat "$T/runners")}" "$@" ;;
    "api repos/owner/myapp/actions/runs?status=in_progress&per_page=100 --jq "*) json "$(cat "$T/runs")" "$@" ;;
    "api repos/owner/myapp/actions/runs/7/jobs --jq "*) json "$(cat "$T/jobs")" "$@" ;;
    *) echo "unexpected call: gh $*" >&2; exit 1 ;;
  esac'
  stub hostname 'echo mac'
  # As slot() starts them: the runner's name is the second from last of the container's arguments.
  echo '[{"Id":"aaaaaaaaaaaa0000","Args":["bash","-c","./run.sh","https://github.com/owner/myapp","mac-1","agent-runner"]},
         {"Id":"bbbbbbbbbbbb0000","Args":["bash","-c","./run.sh","https://github.com/owner/myapp","mac-2","agent-runner"]}]' > "$T/inspect"
  stub docker 'case "$1" in
    info) ;;
    ps) [ "$*" = "ps --quiet --filter label=tinyfactory-runner=owner/myapp" ] && printf "%s\n" aaaaaaaaaaaa bbbbbbbbbbbb ;;
    inspect) [ "$*" = "inspect aaaaaaaaaaaa bbbbbbbbbbbb" ] && cat "$T/inspect" ;;
    stats) printf "%s\n" "aaaaaaaaaaaa CPU 6.39%, memory 838MiB / 7.654GiB" "bbbbbbbbbbbb CPU 0.00%, memory 47MiB / 7.654GiB" ;;
    logs | exec) ;;
    *) echo "unexpected call: docker $*" >&2; exit 1 ;;
  esac'
}

scenario "help prints what each command does and asks nothing outside"
watched
run "$scripts/runner.sh" help
expect_status 0
for line in "pnpm runner [count]" "pnpm runner status" "pnpm runner logs <number>" "pnpm runner shell <number>" "pnpm runner help"; do
  expect_output "$line"
done
[ ! -s "$T/calls" ] || fail "expected no outside call"

scenario "status shows this machine's runners alone: the job one runs with its page, and each one's container with its CPU and memory"
watched
run "$scripts/runner.sh" status
expect_status 0
expect_output "mac-1  ci / review: feat: export forecast as CSV, for 10 minutes
  https://github.com/owner/myapp/actions/runs/7/job/70
  container aaaaaaaaaaaa CPU 6.39%, memory 838MiB / 7.654GiB
mac-2  waiting for a job
  container bbbbbbbbbbbb CPU 0.00%, memory 47MiB / 7.654GiB"
expect_no_output "other-1"
expect_no_output "GitHub Actions 5"
expect_no_call "docker run"
expect_no_call "registration-token"
expect_no_call "gh variable"

scenario "status names once the job of a run started by hand, and says of a runner what GitHub does: busy with no job listed, or offline"
watched
echo "[$(busy 1 mac-1 online true),$(busy 2 mac-2 online true),$(busy 4 mac-3 offline false)]" > "$T/runners"
echo '{"workflow_runs":[{"id":7,"name":"implement","display_title":"implement"}]}' > "$T/runs"
jq -n '{jobs: [{name: "implement", workflow_name: "implement", status: "in_progress", runner_name: "mac-1",
  started_at: (now - 600 | todate), html_url: "https://github.com/owner/myapp/actions/runs/7/job/70"}]}' > "$T/jobs"
run "$scripts/runner.sh" status
expect_status 0
expect_output "mac-1  implement, for 10 minutes"
expect_output "mac-2  busy with a job GitHub does not list yet"
expect_output "mac-3  offline"

scenario "status with no runner of this machine says how to start them"
watched
echo "[$(busy 3 other-1 online true)]" > "$T/runners"
run "$scripts/runner.sh" status
expect_status 0
expect_output "No runner of this machine takes the agent jobs of owner/myapp. Start them with: pnpm runner"
expect_no_call "docker ps"

scenario "logs follows the log of the runner's container, and shell opens a shell in it"
watched
run "$scripts/runner.sh" logs 1
expect_status 0
expect_call "docker logs --follow --tail 100 aaaaaaaaaaaa"
run "$scripts/runner.sh" shell 2
expect_status 0
expect_call "docker exec --interactive --tty bbbbbbbbbbbb bash"

scenario "logs and shell of a runner with no container on this machine say so and touch no container"
watched
for command in logs shell; do
  run "$scripts/runner.sh" "$command" 3
  expect_status 1
  expect_output "No container runs mac-3 for owner/myapp. \`pnpm runner status\` lists this machine's runners."
done
expect_no_call "docker logs"
expect_no_call "docker exec"
