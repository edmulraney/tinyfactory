#!/usr/bin/env bash
# Prints in one word how a saved agent session ended: `usage_limit`, `budget_exhausted` or its `terminal_reason`.
# Usage: session-ending.sh <execution-file>   (the file the Claude action saves; may be empty)
#        Prints `none` for a file it cannot read.
set -uo pipefail

file="${1:-}"
reason=""
if [ -n "$file" ] && [ -f "$file" ]; then
  reason=$(jq -r '(if type == "array" then .[-1] else . end)
    | if type != "object" or .type != "result" then ""
      # Told by the name of the error or the words of its message, whichever the result holds.
      elif .is_error == true and (.api_error == "usage_limit_reached"
        or (.result | type == "string" and test("^You.ve hit your .+ limit"))) then "usage_limit"
      # `--max-budget-usd` names its stop in the subtype, the one field Claude Code documents for it.
      elif .subtype == "error_max_budget_usd" then "budget_exhausted"
      else .terminal_reason // "" end' "$file" 2>/dev/null) || reason=""
fi
# The word tells an interrupted session from outside, worth retrying, from one that ended of its own.
echo "${reason:-none}"
