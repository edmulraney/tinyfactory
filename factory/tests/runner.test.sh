#!/usr/bin/env bash
# Tests for factory/scripts/runner.sh, and for the workflow lines that send a job to the runners it registers.
. "$(dirname "$0")/helpers.sh"

# github: the private repository owner/myapp, which lists the runners in $T/runners; $T/private holds what GitHub says of it.
# With $T/signal-again, the script is sent a second signal while it stops. Calls that fail: every call once $T/offline
# is there, the reads of whether it is private that $T/unread lists by their order, the first request for a token with
# $T/no-token-once, and the removal of each runner whose id $T/refused lists.
github() {
  echo true > "$T/private"
  echo '[]' > "$T/runners"
  : > "$T/unread"; : > "$T/refused"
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
      "variable delete AGENT_RUNNER --repo owner/myapp") [ ! -e "$T/signal-again" ] || kill -TERM "$PPID" ;;
      "api repos/owner/myapp/actions/runners --paginate --jq "*) json "{\"runners\":$(cat "$T/runners")}" "$@" ;;
      "api --method DELETE repos/owner/myapp/actions/runners/"*)
        ! grep -qxF "${4##*/}" "$T/refused" || { echo "gh: HTTP 422" >&2; exit 1; } ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
}
# a_runner <id> <name> <status> [label]: a runner as GitHub lists it.
a_runner() { echo "{\"id\":$1,\"name\":\"$2\",\"status\":\"$3\",\"labels\":[{\"name\":\"self-hosted\"},{\"name\":\"${4:-agent-runner}\"}]}"; }
# machine <count> [checks]: a machine named mac with Docker running, whose every runner waits for a job until its
# container is killed. Once <count> runners have started, the script's sleep of 60 seconds returns [checks] times, none
# unless given, and then stops the script as `kill` does, with GitHub out of reach from then on with $T/offline-when-stopped.
# With $T/public-after-a-job, a runner's job ends at once and leaves the repository public.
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
      [ "$(grep -c "^docker run " "$T/calls")" -lt "$(cat "$T/count")" ] || break
      PATH=${PATH#*:} sleep 0.1
    done
    [ "$(grep -c "^sleep 60" "$T/calls")" -gt "$(cat "$T/checks")" ] || exit 0
    [ ! -e "$T/offline-when-stopped" ] || touch "$T/offline"
    kill -TERM "$PPID"'
}

scenario "a public repository is refused: no runner is registered, no container starts and the variable is not set"
github; machine 2
echo false > "$T/private"
run "$scripts/runner.sh"
expect_status 1
expect_output "owner/myapp is not private, so no runner was started: a stranger's pull request could run on this machine."
expect_no_call "docker"
expect_no_call "registration-token"
expect_no_call "gh variable"

scenario "whether the repository is private cannot be read: it is refused as a public one is"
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

scenario "a count that is not a whole number above zero is refused before GitHub is asked anything"
github; machine 2
for count in 0 two 1.5 -1; do
  run "$scripts/runner.sh" "$count"
  expect_status 2
  expect_output "Usage: runner.sh [count]"
done
[ ! -s "$T/calls" ] || fail "expected no outside call"

scenario "each runner takes one job in a container that is given the token in its environment and nothing of the machine"
github; machine 2
run "$scripts/runner.sh"
expect_status 0
expect_call "gh variable set AGENT_RUNNER --repo owner/myapp --body agent-runner"
expect_calls 2 "docker run --rm "
for name in mac-1 mac-2; do
  expect_call "--ephemeral --replace --unattended --disableupdate >/dev/null && unset RUNNER_TOKEN && exec ./run.sh https://github.com/owner/myapp $name agent-runner"
done
[ "$(cat "$T/tokens")" = "secret-token"$'\n'"secret-token" ] || fail "expected each container to be given the token in its environment, got: $(cat "$T/tokens")"
expect_no_call "secret-token"
for option in " -v" "--volume" "--mount" "--privileged" "--network" "--pid" "--user"; do
  expect_no_call "$option"
done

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

scenario "stopped while another machine's runner is online, it leaves the variable and removes its own runners"
github; machine 1
echo "[$(a_runner 11 mac-1 online),$(a_runner 21 imac-1 online)]" > "$T/runners"
run "$scripts/runner.sh" 1
expect_status 0
expect_calls 1 "docker run --rm "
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
expect_calls 1 "docker run --rm "

scenario "whether the repository is private cannot be read while it runs: it asks again, and neither a runner nor the script ends"
github; machine 1 1
printf '2\n4\n' > "$T/unread"
run "$scripts/runner.sh" 1
expect_status 0
expect_no_output "no longer private"
expect_calls 4 "gh api repos/owner/myapp --jq .private"
expect_calls 1 "docker run --rm "

scenario "GitHub cannot be reached when it stops: its containers are killed all the same, and it says the variable may be left"
github; machine 1
touch "$T/offline-when-stopped"
run "$scripts/runner.sh" 1
expect_status 0
expect_call "docker kill container-mac-1"
expect_output "AGENT_RUNNER could not be deleted. If owner/myapp still has it, agent jobs wait for a runner: delete it in the repository's settings."

scenario "a runner GitHub refuses to remove does not keep the next from being removed"
github; machine 2
echo "[$(a_runner 11 mac-1 offline),$(a_runner 12 mac-2 offline)]" > "$T/runners"
echo 11 > "$T/refused"
run "$scripts/runner.sh"
expect_status 0
expect_output "gh: HTTP 422"
expect_call "gh api --method DELETE repos/owner/myapp/actions/runners/12"

scenario "a workflow sends a job to the owner's runner only when GitHub says the repository is private"
# shellcheck disable=SC2016
runner='    runs-on: ${{ (github.event.repository.private && vars.AGENT_RUNNER) || '\''ubuntu-latest'\'' }}'
home='        if: github.event.repository.private && vars.AGENT_RUNNER'
found=$(grep -h -v '^[[:space:]]*#' "$root"/factory/workflows/*.yml | grep -F AGENT_RUNNER | grep -v -x -F -e "$runner" -e "$home" || true)
[ -z "$found" ] || fail "expected a workflow to read AGENT_RUNNER only beside github.event.repository.private, got:
$found"
for workflow in implement fix retro ci; do
  for line in "$runner" "$home"; do
    [ "$(grep -c -x -F -- "$line" "$root/factory/workflows/$workflow.yml")" = 1 ] || fail "expected $workflow.yml to hold once: $line"
  done
done
