#!/usr/bin/env bash
# Prints the label of the runner an agent job runs on: the owner's while its heartbeat is fresh, GitHub's otherwise.
# Usage: agent-runner.sh [time]   (by a step on GitHub's runner, before an agent job)
#        Reads AGENT_RUNNER, the owner's runner's label, and AGENT_RUNNER_SEEN, the Unix time runner.sh last wrote.
#        [time] is the Unix time the heartbeat's age is measured at: when the job that read the variables started,
#        or now.
set -euo pipefail

label="${AGENT_RUNNER:-}"
seen="${AGENT_RUNNER_SEEN:-}"
at="${1:-$(date +%s)}"
# The heartbeat's maximum age in seconds. runner.sh writes the time each minute (decisions A755a).
limit=180

if [ -n "$label" ] && [[ "$seen" =~ ^[1-9][0-9]*$ ]] && [[ "$at" =~ ^[1-9][0-9]*$ ]] && [ $((at - seen)) -lt "$limit" ]; then
  echo "$label"
else
  echo ubuntu-latest
fi
