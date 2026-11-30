#!/usr/bin/env bash
# Runs the repository's agent jobs on this machine until stopped, each job in a new container that
# holds nothing of the machine's. While it runs, the variable AGENT_RUNNER sends those jobs here.
# Usage: runner.sh [count]   (count: the jobs that may run at once, 2 unless given)
#        Needs Docker running and a gh login that administers the repository.
#        Refuses a repository that is not private: there a stranger's pull request could name the runner.
set -euo pipefail

count="${1:-2}"
[[ "$count" =~ ^[1-9][0-9]*$ ]] || { echo "Usage: runner.sh [count]   (count: the jobs that may run at once)" >&2; exit 2; }
label=agent-runner
image=tinyfactory-runner
here="$(cd "$(dirname "$0")" && pwd)"

repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
# GitHub is asked each time: the repository can be made public while this runs.
private() { [ "$(gh api "repos/$repo" --jq .private)" = true ]; }
private || { echo "$repo is not private, so no runner was started: a stranger's pull request could run on this machine." >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "Docker is not running. Start it, then run this again." >&2; exit 1; }
echo "Building the runner's image"
docker build --pull --quiet --tag "$image" "$here/../runner" >/dev/null

# This machine's runners are told from another machine's by their name.
host=$(hostname -s)
runners() { gh api "repos/$repo/actions/runners" --paginate --jq "$1"; }

pids=""
stop() {
  trap - EXIT INT TERM
  echo "Stopping: agent jobs go back to GitHub's runner"
  # shellcheck disable=SC2086
  [ -z "$pids" ] || kill $pids 2>/dev/null || true
  # The variable first, so a job queued from now on is not left waiting for a runner that has gone.
  # It stays while another machine's runner is online.
  others=$(runners "[.runners[] | select(.status == \"online\" and (.name | startswith(\"$host-\") | not) and any(.labels[]; .name == \"$label\"))] | length")
  [ "$others" -gt 0 ] || gh variable delete AGENT_RUNNER --repo "$repo" 2>/dev/null || true
  containers=$(docker ps --quiet --filter "label=$image=$repo")
  # shellcheck disable=SC2086
  [ -z "$containers" ] || docker kill $containers >/dev/null
  # A killed container's runner stays registered, offline, until it is removed.
  for id in $(runners ".runners[] | select(.name | startswith(\"$host-\")) | .id"); do
    gh api --method DELETE "repos/$repo/actions/runners/$id"
  done
}
trap stop EXIT INT TERM

# slot <number>: registers a runner that takes one job and leaves, again and again.
slot() {
  while private; do
    token=$(gh api --method POST "repos/$repo/actions/runners/registration-token" --jq .token)
    # The token reaches the container in its environment, never on a command line another process can read.
    RUNNER_TOKEN="$token" docker run --rm --label "$image=$repo" --env RUNNER_TOKEN "$image" bash -c \
      './config.sh --url "$0" --token "$RUNNER_TOKEN" --name "$1" --labels "$2" --ephemeral --replace --unattended --disableupdate >/dev/null && unset RUNNER_TOKEN && exec ./run.sh' \
      "https://github.com/$repo" "$host-$1" "$label" || sleep 10
  done
}

for number in $(seq 1 "$count"); do
  slot "$number" &
  pids="$pids $!"
done
gh variable set AGENT_RUNNER --repo "$repo" --body "$label"
echo "$count runner(s) take the agent jobs of $repo. Stop with Ctrl-C."

while sleep 60; do
  private || { echo "$repo is no longer private" >&2; exit 1; }
done
