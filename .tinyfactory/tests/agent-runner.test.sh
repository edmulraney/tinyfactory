#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/agent-runner.sh, which chooses the runner of an agent job.
. "$(dirname "$0")/helpers.sh"

now=1764500000
# chosen <AGENT_RUNNER> <AGENT_RUNNER_SEEN> [time]: runs the script at $now with the variables as given, `-` leaving one
# unset, and the time given.
chosen() {
  stub date '[ "$1" = +%s ] && echo '"$now"
  local variables=()
  [ "$1" = - ] || variables+=("AGENT_RUNNER=$1")
  [ "$2" = - ] || variables+=("AGENT_RUNNER_SEEN=$2")
  shift 2
  run env -u AGENT_RUNNER -u AGENT_RUNNER_SEEN ${variables[@]+"${variables[@]}"} "$scripts/agent-runner.sh" "$@"
}

scenario "a heartbeat written in the last three minutes sends the job to the owner's runner"
for age in 0 60 179; do
  chosen agent-runner $((now - age))
  expect_status 0
  [ "$out" = agent-runner ] || fail "expected a heartbeat $age seconds old to give agent-runner, got: $out"
done

scenario "a heartbeat three minutes old or more sends the job to GitHub's runner"
for age in 180 181 86400; do
  chosen agent-runner $((now - age))
  expect_status 0
  [ "$out" = ubuntu-latest ] || fail "expected a heartbeat $age seconds old to give ubuntu-latest, got: $out"
done

scenario "a heartbeat that is missing or is not a time sends the job to GitHub's runner"
for seen in - "" abc 12.5 "-60" "$now abc" 0999; do
  chosen agent-runner "$seen"
  expect_status 0
  [ "$out" = ubuntu-latest ] || fail "expected the heartbeat '$seen' to give ubuntu-latest, got: $out"
done

scenario "with no label of the owner's runner the job goes to GitHub's runner, whatever the heartbeat says"
for label in - ""; do
  chosen "$label" "$now"
  expect_status 0
  [ "$out" = ubuntu-latest ] || fail "expected AGENT_RUNNER '$label' to give ubuntu-latest, got: $out"
done

scenario "given the time its job started, the heartbeat's age is taken then, not now"
chosen agent-runner $((now - 1000)) $((now - 900))
[ "$out" = agent-runner ] || fail "expected a heartbeat 100 seconds old when the job started to give agent-runner, got: $out"
chosen agent-runner $((now - 100)) $((now - 100 + 180))
[ "$out" = ubuntu-latest ] || fail "expected a heartbeat 180 seconds old when the job started to give ubuntu-latest, got: $out"
chosen agent-runner $((now - 60)) ""
[ "$out" = agent-runner ] || fail "expected an empty time to be taken as now, got: $out"
chosen agent-runner $((now - 60)) soon
[ "$out" = ubuntu-latest ] || fail "expected a time that is not a number to give ubuntu-latest, got: $out"
