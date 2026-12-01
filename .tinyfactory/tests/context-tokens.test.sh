#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/context-tokens.sh, which counts the parts of the block every turn of a session reads.
. "$(dirname "$0")/helpers.sh"

# context <system prompt> <tools> <skills>: what `claude -p /context --output-format json` prints, with a rule file of
# each kind: the user's own file is the person's, not the project's.
context() {
  jq -cn --arg system "$1" --arg tools "$2" --arg skills "$3" '{type: "result", result: (
    "## Context Usage\n\n### Estimated usage by category\n\n| Category | Tokens | Percentage |\n|----------|--------|------------|\n"
    + "| System prompt | \($system) | 0.2% |\n| System tools | \($tools) | 0.7% |\n| System tools (deferred) | 14.3k | 1.4% |\n"
    + "| Memory files | 4.4k | 0.4% |\n" + (if $skills == "" then "" else "| Skills | \($skills) | 0.3% |\n" end)
    + "| Free space | 950k | 95.0% |\n\n### Memory Files\n\n| Type | Path | Tokens |\n|------|------|--------|\n"
    + "| Project | /repo/CLAUDE.md | 2.3k |\n| Project | /repo/TASTE.md | 994 |\n| User | /home/me/.claude/CLAUDE.md | 5k |\n\n"
    + "### Skills\n\n| Skill | Source | Tokens |\n|-------|--------|--------|\n| ticket | Project | ~60 |\n")}'
}
# A /context that counts the skill appended to the system prompt: 2.5k more than the 2.4k without it.
stub_context() {
  context 2.4k 6.8k 3.4k > "$T/plain.json"
  context 4.9k 6.8k 3.4k > "$T/skill.json"
  stub claude 'echo "memory=${CLAUDE_CODE_DISABLE_AUTO_MEMORY:-on}" >> "$T/calls"
    case "$*" in *--append-system-prompt-file*) cat "$T/skill.json" ;; *) cat "$T/plain.json" ;; esac'
}
# transcript <file> <memory folder or ""> <command of the first tool call>: a saved session, as an array of messages,
# whose first request read 2 + 10960 + 14724 tokens.
transcript() {
  mkdir -p "$(dirname "$1")"
  jq -n --arg memory "$2" --arg command "$3" '[
    {type: "system", subtype: "init", model: "claude-opus-5-5", tools: ["Task", "Bash", "Read"],
     memory_paths: (if $memory == "" then null else {auto: $memory} end)},
    {type: "assistant", message: {id: "m1", usage: {input_tokens: 2, cache_creation_input_tokens: 10960, cache_read_input_tokens: 14724},
     content: [{type: "tool_use", name: "Bash", input: {command: $command}}]}},
    {type: "user", message: {content: [{type: "tool_result", content: "the skill"}]}},
    {type: "assistant", message: {id: "m2", usage: {input_tokens: 2, cache_creation_input_tokens: 2808, cache_read_input_tokens: 25684},
     content: [{type: "text", text: "done"}]}}
  ]' > "$1"
}
skill_file() { mkdir -p .claude/skills/factory-engineer && echo "# Factory engineer" > .claude/skills/factory-engineer/SKILL.md; }

scenario "a session's row gives each part /context counts, the skill it read, their sum and what its first request read"
skill_file
transcript issue-7/20261201T172519Z-fred-run123.json /home/runner/memory "cat .claude/skills/factory-engineer/SKILL.md && gh issue view 7"
# A reviewer subagent it starts later reads its own skill, which is not the session's.
mkdir -p .claude/skills/review-code && echo "# Code review" > .claude/skills/review-code/SKILL.md
jq '.[3].message.content += [{type: "tool_use", name: "Agent", input: {prompt: "Read .claude/skills/review-code/SKILL.md"}}]' \
  issue-7/20261201T172519Z-fred-run123.json > later.json && mv later.json issue-7/20261201T172519Z-fred-run123.json
stub_context
run "$scripts/context-tokens.sh" issue-7/20261201T172519Z-fred-run123.json
expect_status 0
expect_output "| Agent | System prompt | Tool definitions | Rule files | Skills listed | Skill | Counted | First request |"
# 2400 + 6800 + (2300 + 994) + 3400 + (4900 - 2400): the user's own rule file is left out.
expect_output "| fred | 2400 | 6800 | 3294 | 3400 | 2500 | 18394 | 25686 |"
expect_call "claude -p /context --output-format json --model claude-opus-5-5 --tools Task,Bash,Read"
expect_call "--tools Task,Bash,Read --append-system-prompt-file .claude/skills/factory-engineer/SKILL.md"
expect_no_call "review-code"

scenario "a session with auto memory on is counted with it on, and one without it with it off, whatever the caller's environment"
skill_file
transcript pr-8/20261201T174724Z-adam-run1.json /home/runner/memory "cat .claude/skills/factory-engineer/SKILL.md"
transcript pr-8/20261201T174730Z-ryan-run2.json "" "cat .claude/skills/factory-engineer/SKILL.md"
stub_context
run env CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 "$scripts/context-tokens.sh" pr-8/20261201T174724Z-adam-run1.json
expect_status 0
expect_calls 2 "memory=on"
expect_no_call "memory=1"
: > "$T/calls"
run env -u CLAUDE_CODE_DISABLE_AUTO_MEMORY "$scripts/context-tokens.sh" pr-8/20261201T174730Z-ryan-run2.json
expect_status 0
expect_calls 2 "memory=1"
expect_no_call "memory=on"

scenario "a session whose first tool call names no skill counts none, and /context runs once for it"
skill_file
transcript pr-9/20261201T174730Z-ryan-run3.json "" "git diff main"
# A reviewer's later call names a skill the pull request changes, which is not the reviewer's own.
jq '.[3].message.content += [{type: "tool_use", name: "Bash", input: {command: "git diff main -- .claude/skills/factory-engineer/SKILL.md"}}]' \
  pr-9/20261201T174730Z-ryan-run3.json > later.json && mv later.json pr-9/20261201T174730Z-ryan-run3.json
stub_context
run "$scripts/context-tokens.sh" pr-9/20261201T174730Z-ryan-run3.json
expect_status 0
expect_output "| ryan | 2400 | 6800 | 3294 | 3400 | 0 | 15894 | 25686 |"
expect_calls 1 "claude -p /context"
expect_no_call "--append-system-prompt-file"

scenario "a skill this checkout does not hold counts none"
transcript pr-9/20261201T174730Z-fred-run4.json "" "cat .claude/skills/gone/SKILL.md"
stub_context
run "$scripts/context-tokens.sh" pr-9/20261201T174730Z-fred-run4.json
expect_status 0
expect_output "| fred | 2400 | 6800 | 3294 | 3400 | 0 | 15894 | 25686 |"
expect_no_call "--append-system-prompt-file"

scenario "a session that made no request says so in its first request"
jq -n '[{type: "system", subtype: "init", model: "claude-opus-5-5", tools: []}]' > 20261201T000000Z-retro-run5.json
stub_context
run "$scripts/context-tokens.sh" 20261201T000000Z-retro-run5.json
expect_status 0
expect_output "| retro | 2400 | 6800 | 3294 | 3400 | 0 | 15894 | none |"
expect_call $'--tools \n'

scenario "one row is printed for each transcript, in the order given"
skill_file
transcript a/20261201T000001Z-fred-run6.json "" "cat .claude/skills/factory-engineer/SKILL.md"
transcript b/20261201T000002Z-adam-run7.json "" "git log"
stub_context
run "$scripts/context-tokens.sh" a/20261201T000001Z-fred-run6.json b/20261201T000002Z-adam-run7.json
expect_status 0
[ "$(grep -c '^| [a-z]* | [0-9]' <<<"$out")" = 2 ] && [ "$(grep '^| [a-z]* | [0-9]' <<<"$out" | cut -d ' ' -f 2 | paste -s -d , -)" = fred,adam ] \
  || fail "expected a row for fred, then one for adam"

scenario "a /context that fails or prints no context usage stops the table with a message naming the transcript"
transcript pr-10/20261201T000000Z-fred-run8.json "" "git log"
for answer in 'exit 1' 'echo "{\"type\":\"result\",\"result\":\"Not logged in\"}"' 'echo not json'; do
  stub claude "$answer"
  run "$scripts/context-tokens.sh" pr-10/20261201T000000Z-fred-run8.json
  expect_status 1
  expect_output "claude -p /context printed no context usage for pr-10/20261201T000000Z-fred-run8.json, so its parts are not counted."
  expect_no_output "| fred |"
done

scenario "a file that is not a transcript, or holds no first message, stops with a message naming it"
stub_context
echo 'not json' > broken.json
run "$scripts/context-tokens.sh" broken.json
expect_status 1
expect_output "broken.json is not a transcript Claude Code wrote, so its parts are not counted."
echo '[{"type": "result"}]' > lesson.json
run "$scripts/context-tokens.sh" lesson.json
expect_status 1
expect_output "lesson.json holds no first message naming the session's tools, so its parts are not counted."
expect_no_call "claude"

scenario "with no transcript it prints its usage"
run "$scripts/context-tokens.sh"
expect_status 1
expect_output "Usage: context-tokens.sh <transcript>..."
