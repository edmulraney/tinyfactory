#!/usr/bin/env bash
# Prints the label of the runner an agent job runs on: the owner's while its heartbeat is fresh, GitHub's otherwise.
# Usage: agent-runner.sh [time]   (by a step on GitHub's runner, before an agent job)
#        Reads AGENT_RUNNER, the owner's runner's label, and AGENT_RUNNER_SEEN, the time in seconds since 1970 that
#        runner.sh last wrote while it runs. The heartbeat's age is taken at [time], in seconds since 1970, which is
#        when the job that read the variables started; now unless given.
set -euo pipefail

label="${AGENT_RUNNER:-}"
seen="${AGENT_RUNNER_SEEN:-}"
at="${1:-$(date +%s)}"
# Seconds. runner.sh writes the time each minute (decisions A755a).
limit=180

if [ -n "$label" ] && [[ "$seen" =~ ^[1-9][0-9]*$ ]] && [[ "$at" =~ ^[1-9][0-9]*$ ]] && [ $((at - seen)) -lt "$limit" ]; then
  echo "$label"
else
  echo ubuntu-latest
fi
