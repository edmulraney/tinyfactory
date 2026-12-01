#!/usr/bin/env bash
# Prints a retro's prompt: what it is of, where its files are, which sessions were unusual and the run's facts.
# Usage: retro-prompt.sh <subject> <sessions-dir>
#        sessions-dir is a checkout of the sessions branch holding facts.json, as run-facts.sh printed it, and
#        tickets.json when the open tickets could be listed. For the facts of a pull request it names each session over
#        twice its agent's median turns or interrupted at its turn limit (measures.sh unusual), which needs GH_TOKEN
#        (contents: read); when measures.jsonl cannot be downloaded, the prompt says so and the retro goes on.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
die() { echo "$1" >&2; exit 1; }
usage="Usage: retro-prompt.sh <subject> <sessions-dir>"
subject="${1:?$usage}"; sessions="${2:?$usage}"

facts=$(jq -ce 'select(type == "object")' "$sessions/facts.json" 2>/dev/null) \
  || die "$sessions/facts.json holds no facts that can be read, so the retro has no prompt."

unusual=""
# measures.jsonl records a pull request's sessions, so only a pull request's are compared with it. A session with no cost,
# unreadable or ended with no result, is left out, as ticket-cost.sh leaves it out of the record.
if jq -e '(.pr | type) == "number" and any(.agents[]?; .cost_usd != null)' <<<"$facts" >/dev/null; then
  if found=$(jq -c '.agents |= map(select(.cost_usd != null))' <<<"$facts" | "$script_dir/measures.sh" unusual 2>&1); then
    unusual=${found:-"No session took more than twice its agent's median turns or was interrupted at its turn limit."}
  else
    # measures.sh says what it could not read, and that the unusual sessions are not known.
    unusual="$found"
    echo "$found" >&2
  fi
fi

tickets="The open tickets could not be listed."
[ ! -f "$sessions/tickets.json" ] || tickets="The open tickets are in $sessions/tickets.json."

# The action passes the prompt to its process in one environment variable, which Linux caps at 131072 bytes.
logs=""
if [ "$(printf '%s' "$facts" | wc -c)" -gt 100000 ]; then
  facts=$(jq -c 'del(.failed[]?.log, .changed_steps[]?.log)' <<<"$facts")
  logs=" The steps' logs are left out here, to keep the prompt within what the action can pass; $sessions/facts.json holds them."
fi

# The facts are one line of JSON, so no log in them can end the prompt's multi-line step output early.
cat <<EOF
Read .claude/skills/retro/SKILL.md and follow it for $subject in this repository.
Transcripts are under $sessions/ at the paths the facts list. Earlier lessons are the JSON files in $sessions/lessons/.
$tickets
${unusual:+$unusual
}The run's facts, which $sessions/facts.json also holds.$logs
$facts
EOF
