#!/usr/bin/env bash
# Writes what one session reviewing for both Adam and Ryan is given (decisions A908), for review.sh and benchmark.sh.
# Usage: ADAM_PROMPT=... RYAN_PROMPT=... ADAM_SCHEMA=<json> RYAN_SCHEMA=<json> join-reviews.sh <adam's skill> <ryan's skill> <directory>
#        Writes to the directory skills.md, both skills; schema.json, both formats under adam and ryan; and prompt.md,
#        both prompts. A skill it cannot read or a format that is not JSON ends in exit 1, with none of them written.
set -uo pipefail

[ $# -eq 3 ] || { echo "Usage: join-reviews.sh <adam's skill> <ryan's skill> <directory>" >&2; exit 2; }
skills=$(cat "$1" && echo && cat "$2") \
  || { echo "join-reviews.sh: $1 or $2 could not be read, so one session cannot be given both skills." >&2; exit 1; }
schema=$(jq -cn --argjson adam "${ADAM_SCHEMA:-}" --argjson ryan "${RYAN_SCHEMA:-}" \
  '{type: "object", properties: {adam: $adam, ryan: $ryan}, required: ["adam", "ryan"], additionalProperties: false}') \
  || { echo "join-reviews.sh: ADAM_SCHEMA or RYAN_SCHEMA is not JSON, so one session cannot be given both formats." >&2; exit 1; }
mkdir -p "$3" \
  && printf '%s\n' "$skills" > "$3/skills.md" \
  && printf '%s\n' "$schema" > "$3/schema.json" \
  && printf '%s\n' "One session gives both reviews: Adam's findings go in adam, and Ryan's in ryan.

${ADAM_PROMPT:-}

${RYAN_PROMPT:-}" > "$3/prompt.md" \
  || { rm -f "$3/skills.md" "$3/schema.json" "$3/prompt.md"; echo "join-reviews.sh: could not write to $3." >&2; exit 1; }
