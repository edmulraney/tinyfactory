#!/usr/bin/env bash
# Tests that every agent a workflow runs starts with only the tools its job uses, and with no auto memory.
. "$(dirname "$0")/helpers.sh"

# steps <file>: each step of the workflow that runs an agent, on one line, its comments left out.
steps() {
  grep -v '^[[:space:]]*#' "$1" | awk '
    /^      - / { if (step ~ launch) print step; step = "" }
    { step = step " " $0 }
    END { if (step ~ launch) print step }' launch='uses: anthropics/claude-code-action@|  (claude -p|[.]tinyfactory/scripts/review[.]sh sessions) '
}

# An agent given every tool reads up to 8,000 more tokens a turn of tools and skills (decisions A901b).
scenario "every agent a workflow runs is given the tools it may hold at all"
count=0
for file in "$root"/.tinyfactory/workflows/*.yml; do
  while IFS= read -r step; do
    count=$((count + 1))
    [[ "$step" == *'--tools "'* ]] || fail "expected the step of ${file##*/} that runs an agent to give --tools: ${step:0:120}"
  done < <(steps "$file")
done
[ "$count" -gt 0 ] || fail "expected the workflows to run at least one agent"

# Auto memory adds 700 tokens to every turn, measured in #901, and a runner loses the memory when its job ends.
scenario "every agent a workflow runs starts with auto memory off"
for file in "$root"/.tinyfactory/workflows/*.yml; do
  shared=$(grep -E '^  AGENT_SETTINGS: ' "$file" || true)
  while IFS= read -r step; do
    if [[ "$step" == *'env.AGENT_SETTINGS'* || "$step" == *'"$AGENT_SETTINGS"'* ]]; then
      [[ "$shared" == *'"CLAUDE_CODE_DISABLE_AUTO_MEMORY":"1"'* ]] \
        || fail "expected AGENT_SETTINGS in ${file##*/} to set CLAUDE_CODE_DISABLE_AUTO_MEMORY to 1"
    else
      [[ "$step" == *'"CLAUDE_CODE_DISABLE_AUTO_MEMORY":"1"'* || "$step" == *'CLAUDE_CODE_DISABLE_AUTO_MEMORY: "1"'* ]] \
        || fail "expected the step of ${file##*/} that runs an agent to set CLAUDE_CODE_DISABLE_AUTO_MEMORY to 1: ${step:0:120}"
    fi
  done < <(steps "$file")
done

scenario "an engineer whose skill starts reviewer subagents holds the Agent tool, and SendMessage behind ToolSearch"
for skill in factory-engineer implement; do
  grep -q 'Start two subagents' "$root/.claude/skills/$skill/SKILL.md" || fail "expected the $skill skill to start reviewer subagents"
done
# Fred's and Esme's tools are the engineer step's first; Rosa's replace them.
given=$(grep -m 1 -E '^ *available="' "$root/.tinyfactory/workflows/implement.yml" | cut -d '"' -f 2)
for tool in Agent SendMessage ToolSearch; do
  [[ ",$given," == *",$tool,"* ]] || fail "expected the tools of Fred's and Esme's builds to hold $tool, got: $given"
done
