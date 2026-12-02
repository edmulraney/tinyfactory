#!/usr/bin/env bash
# Runs the repository's agent jobs on this machine, each in a new container off its files and network, and shows them.
# Usage: runner.sh [count] | status | logs <number> | shell <number> | help   (usage below says what each does)
#        Needs Docker running and a gh login that administers the repository.
#        While it runs, the repository variable AGENT_RUNNER sends those jobs here (decisions A744a), and
#        AGENT_RUNNER_SEEN holds the time it last wrote, which keeps them coming (decisions A755a).
#        Rejects a repository that is not private: there a stranger's pull request could name the runner.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: pnpm runner [count]          run this repository's agent jobs on this machine until Ctrl-C (count: the jobs at once, 2 unless given)
       pnpm runner status           this machine's runners: the job each runs, and its container's CPU and memory
       pnpm runner logs <number>    follow the log of runner <number>, as status numbers it
       pnpm runner shell <number>   open a shell in the container of runner <number>
       pnpm runner help             print this
USAGE
}
command=start; count=2; number=""
case "${1:-}" in
  help) usage; exit 0 ;;
  status) command=status ;;
  logs | shell)
    command=$1; number="${2:-}"
    [[ "$number" =~ ^[1-9][0-9]*$ ]] || { usage >&2; exit 2; } ;;
  *)
    count="${1:-2}"
    [[ "$count" =~ ^[1-9][0-9]*$ ]] || { usage >&2; exit 2; } ;;
esac
label=agent-runner
image=tinyfactory-runner
here="$(cd "$(dirname "$0")" && pwd)"

repo=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
# This machine's runners are named after it plus a number, which tells them from another machine's.
host=$(hostname -s)
own=".name | sub(\"-[0-9]+\$\"; \"\") == \"$host\""
runners() { gh api "repos/$repo/actions/runners" --paginate --jq "$1"; }
docker_runs() { docker info >/dev/null 2>&1 || { echo "Docker is not running. Start it, then run this again." >&2; exit 1; }; }

# containers: a line "<container> <runner's name>" for each container that runs one of this repository's runners here.
# The name is the one slot() gives the container, second from last of its arguments.
containers() {
  local ids
  ids=$(docker ps --quiet --filter "label=$image=$repo")
  # shellcheck disable=SC2086
  [ -z "$ids" ] || docker inspect $ids | jq -r '.[] | "\(.Id[0:12]) \(.Args[-2])"'
}

if [ "$command" = status ]; then
  docker_runs
  listed=$(runners "[.runners[] | select($own)] | sort_by(.name)[] | \"\(.name) \(.status) \(.busy)\"") \
    || { echo "This machine's runners could not be read from GitHub." >&2; exit 1; }
  [ -n "$listed" ] || { echo "No runner of this machine takes the agent jobs of $repo. Start them with: pnpm runner"; exit 0; }
  # A line "<runner's name>\t<what it runs>\t<the job's page>" for each job a runner has in hand.
  jobs=""
  while IFS=$'\t' read -r run title; do
    while IFS=$'\t' read -r runner minutes job page; do
      jobs+="$runner"$'\t'"$job$title, for $minutes minutes"$'\t'"$page"$'\n'
    done < <(gh api "repos/$repo/actions/runs/$run/jobs" --jq '.jobs[] | select(.status == "in_progress" and (.runner_name // "") != "")
      | [.runner_name, ((now - (.started_at | fromdateiso8601)) / 60 | floor), ([.workflow_name, .name] | unique | join(" / ")), .html_url] | @tsv')
  # A run started by hand has its workflow's name as its title, which the job already says.
  done < <(gh api "repos/$repo/actions/runs?status=in_progress&per_page=100" \
    --jq '.workflow_runs[] | [.id, (if .display_title == .name then "" else ": \(.display_title)" end)] | @tsv')
  held=$(containers)
  stats=""
  # shellcheck disable=SC2046
  [ -z "$held" ] || stats=$(docker stats --no-stream --format '{{.ID}} CPU {{.CPUPerc}}, memory {{.MemUsage}}' $(cut -d' ' -f1 <<<"$held"))
  while read -r name status busy; do
    IFS=$'\t' read -r what page < <(awk -F'\t' -v name="$name" '$1 == name { print $2 "\t" $3; exit }' <<<"$jobs") || true
    if [ -n "$what" ]; then
      echo "$name  $what"
      echo "  $page"
    elif [ "$busy" = true ]; then echo "$name  busy with a job GitHub does not list yet"
    elif [ "$status" = online ]; then echo "$name  waiting for a job"
    else echo "$name  $status"
    fi
    container=$(awk -v name="$name" '$2 == name { print $1 }' <<<"$held")
    [ -z "$container" ] || echo "  container $(grep -m1 "^$container " <<<"$stats" || echo "$container")"
  done <<<"$listed"
  exit 0
fi
if [ "$command" = logs ] || [ "$command" = shell ]; then
  docker_runs
  container=$(containers | awk -v name="$host-$number" '$2 == name { print $1 }')
  [ -n "$container" ] || { echo "No container runs $host-$number for $repo. \`pnpm runner status\` lists this machine's runners." >&2; exit 1; }
  [ "$command" = shell ] || exec docker logs --follow --tail 100 "$container"
  exec docker exec --interactive --tty "$container" bash
fi

# GitHub is asked each time: the repository can be made public while this runs.
private() { gh api "repos/$repo" --jq .private; }
[ "$(private)" = true ] || { echo "$repo is not private, so no runner was started: a stranger's pull request could run on this machine." >&2; exit 1; }
docker_runs
echo "Building the runner's image"
docker build --pull --quiet --tag "$image" "$here/../runner" >/dev/null
container=(--cap-add NET_ADMIN --user root "$image" firewall)
if ! docker run --rm "${container[@]}" true; then
  # The owner takes the exposure .tinyfactory/runner/README.md records over no runner at all.
  echo "Docker here cannot shut a runner's container out of private addresses and this machine, so an agent job can reach both." >&2
  container=("$image")
fi

pids=""
stop() {
  # pnpm sends the script the terminal's Ctrl-C a second time, which would end it here with its runners left.
  trap '' INT TERM
  # Each step is tried whatever became of the one before: GitHub can be out of reach when Docker is not.
  set +e
  echo "Stopping: agent jobs go back to GitHub's runner"
  # shellcheck disable=SC2086
  [ -z "$pids" ] || kill $pids 2>/dev/null
  # The variables first, so a job queued from now on is not left waiting for a runner that has gone.
  # They stay while another machine's runner is online.
  others=$(runners "[.runners[] | select(.status == \"online\" and ($own | not) and any(.labels[]; .name == \"$label\"))] | length")
  if [ "${others:-0}" -eq 0 ]; then
    # Left behind, it is never read once AGENT_RUNNER is gone.
    gh variable delete AGENT_RUNNER_SEEN --repo "$repo" 2>/dev/null
    gh variable delete AGENT_RUNNER --repo "$repo" 2>/dev/null \
      || echo "AGENT_RUNNER could not be deleted: agent jobs go to GitHub's runner once this machine's last heartbeat is 3 minutes old." >&2
  fi
  containers=$(docker ps --quiet --filter "label=$image=$repo")
  # shellcheck disable=SC2086
  [ -z "$containers" ] || docker kill $containers >/dev/null
  # A killed container's runner stays registered, offline, until it is removed.
  for id in $(runners ".runners[] | select($own) | .id"); do
    gh api --method DELETE "repos/$repo/actions/runners/$id"
  done
}
trap stop EXIT
# A trap that ran stop and returned would leave the loop below going with no runner.
trap 'exit 0' INT TERM

# slot <number>: registers a runner that takes one job and leaves, again and again, until GitHub says the repository is public.
slot() {
  local response token
  while :; do
    response=$(private) || true
    [ "$response" != false ] || return 0
    # A failed call is retried: a slot that ended would leave AGENT_RUNNER set with one runner fewer to take a job.
    # The token reaches the container in its environment, never on a command line another process can read.
    # containers() reads the runner's name from where it stands among these arguments.
    [ "$response" = true ] && token=$(gh api --method POST "repos/$repo/actions/runners/registration-token" --jq .token) \
      && RUNNER_TOKEN="$token" docker run --rm --label "$image=$repo" --env RUNNER_TOKEN "${container[@]}" bash -c \
        './config.sh --url "$0" --token "$RUNNER_TOKEN" --name "$1" --labels "$2" --ephemeral --replace --unattended --disableupdate >/dev/null && unset RUNNER_TOKEN && exec ./run.sh' \
        "https://github.com/$repo" "$host-$1" "$label" \
      || sleep 10
  done
}

for number in $(seq 1 "$count"); do
  slot "$number" &
  pids="$pids $!"
done
# heartbeat: writes the time, which an agent job reads to choose this machine's runners over GitHub's, while GitHub
# lists one of them online. Written while Docker was stopped, or no runner could register, it sent jobs to a label no runner served (#765).
heartbeat() {
  local online
  online=$(runners ".runners[] | select(($own) and .status == \"online\") | .id") || {
    echo "This machine's runners could not be read from GitHub, so the heartbeat was not written." >&2
    return 0
  }
  if [ -z "$online" ]; then
    echo "GitHub lists no runner of this machine online, so the heartbeat was not written: agent jobs go to GitHub's runner once it is 3 minutes old." >&2
    return 0
  fi
  gh variable set AGENT_RUNNER_SEEN --repo "$repo" --body "$(date +%s)" \
    || echo "The heartbeat could not be written: agent jobs go to GitHub's runner once it is 3 minutes old." >&2
}
gh variable set AGENT_RUNNER --repo "$repo" --body "$label"
echo "$count runner(s) take the agent jobs of $repo. Stop with Ctrl-C."

# Waited for in the background: bash runs a trap only once the command in front of it ends.
while sleep 60 & wait $!; do
  [ "$(private)" != false ] || { echo "$repo is no longer private" >&2; exit 1; }
  heartbeat
done
