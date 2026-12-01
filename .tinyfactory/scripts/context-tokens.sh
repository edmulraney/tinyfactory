#!/usr/bin/env bash
# Prints, for each saved session, the tokens of each part of the block that every turn of the session reads first.
# Usage: context-tokens.sh <transcript>...   (by hand, from the repo root, with Claude Code installed)
#        A transcript is a session's file on the sessions branch, such as pr-12/20261201T172753Z-adam-run1.json.
#        Its first message names the session's model and tools, and whether auto memory was on. Claude Code's
#        /context, which calls no model, counts what a session started that way loads from this checkout: the system
#        prompt, the tool definitions, the rule files (CLAUDE.md and what it imports) and the skills listed. The skill
#        is the .claude/skills/<name>/SKILL.md the session's first tool call names, counted as /context counts text
#        added to the system prompt: a reviewer's own skill is in its system prompt, and a later call may name one it
#        reviews. "First request" is what the session's first request to the model read.
set -euo pipefail

die() { echo "$1" >&2; exit 1; }
[ $# -gt 0 ] || die "Usage: context-tokens.sh <transcript>..."

# The tokens of one /context table cell: 994, 2.4k or ~70.
# shellcheck disable=SC2016
parts='
  def tokens: ltrimstr("~") | if endswith("k") then rtrimstr("k") | tonumber * 1000 else tonumber end | round;
  [.result | split("\n")[] | select(startswith("| ")) | split("|") | map(gsub("^ +| +$"; "")) | .[1:-1]] as $rows
  | def category($name): [$rows[] | select(.[0] == $name) | .[1] | tokens] | add // 0;
  {system: category("System prompt"), tools: category("System tools"), skills: category("Skills"),
   rules: ([$rows[] | select(.[0] == "Project" and length == 3) | .[2] | tokens] | add // 0)}'

# counted <transcript> <arguments>...: the parts /context counts for a session started with the arguments.
counted() {
  local file="$1" response
  shift
  response=$("${memory[@]}" claude -p /context --output-format json "$@" </dev/null) \
    && jq -ce 'select(.result | type == "string" and contains("Context Usage"))' <<<"$response" >/dev/null 2>&1 \
    || die "claude -p /context printed no context usage for $file, so its parts are not counted. It printed: ${response:-nothing}"
  jq -c "$parts" <<<"$response"
}

echo "| Agent | System prompt | Tool definitions | Rule files | Skills listed | Skill | Counted | First request |"
echo "|---|---|---|---|---|---|---|---|"
for file in "$@"; do
  session=$(jq -cs '[.[] | if type == "array" then .[] else . end]' "$file" 2>/dev/null) \
    || die "$file is not a transcript Claude Code wrote, so its parts are not counted."
  start=$(jq -ce 'first(.[] | select(.type == "system" and .subtype == "init"))' <<<"$session") \
    || die "$file holds no first message naming the session's tools, so its parts are not counted."
  agent=$(basename "$file" | sed -E 's/^[0-9TZ]+-(.*)-run[0-9a-z]+\.json$/\1/')
  args=(--model "$(jq -r .model <<<"$start")" --tools "$(jq -r '.tools | join(",")' <<<"$start")")
  # A session with auto memory on names the folder it keeps memories in.
  if jq -e '.memory_paths.auto' <<<"$start" >/dev/null; then memory=(env -u CLAUDE_CODE_DISABLE_AUTO_MEMORY)
  else memory=(env CLAUDE_CODE_DISABLE_AUTO_MEMORY=1); fi
  skill=$(jq -r 'first(.[] | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use")) // {} | .input | tostring
    | [scan("\\.claude/skills/[a-z0-9-]+/SKILL\\.md")] | first // empty' <<<"$session")

  without=$(counted "$file" "${args[@]}")
  if [ -n "$skill" ] && [ -f "$skill" ]; then
    with=$(counted "$file" "${args[@]}" --append-system-prompt-file "$skill")
  else
    with="$without"
  fi
  first=$(jq -r 'first(.[] | select(.type == "assistant" and .message.usage != null) | .message.usage
    | (.input_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0)) // "none"' <<<"$session")
  jq -nr --arg agent "$agent" --arg first "$first" --argjson without "$without" --argjson with "$with" '
    ($with.system - $without.system) as $skill
    | "| \($agent) | \($without.system) | \($without.tools) | \($without.rules) | \($without.skills) | \($skill) | "
      + "\($without.system + $without.tools + $without.rules + $without.skills + $skill) | \($first) |"'
done
