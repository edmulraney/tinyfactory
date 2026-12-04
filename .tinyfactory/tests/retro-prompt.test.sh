#!/usr/bin/env bash
# Tests for retro-prompt.sh, which writes a retro's prompt with the run's facts, and the step of retro.yml that runs it.
. "$(dirname "$0")/helpers.sh"

# The facts of pull request #72: a build by fred of 91 turns, a review by adam of 12, a transcript that could not be
# read, a review by adam that ended with no result, and a failed ci job.
pr_facts() {
  mkdir -p .sessions
  jq -n '{pr: 72, issue: 57, title: "feat: test", outcome: "merged", fix_rounds: 1, owner_rounds: 0,
    failed_jobs: [{job: "test", times: 1}],
    agents: [{role: "fred", file: "issue-57/20261201T100000Z-fred-run1.json", turns: 91, cost_usd: 4.5, seconds: 1200, terminal_reason: "completed"},
             {role: "adam", file: "pr-72/20261201T110000Z-adam-run2.json", turns: 12, cost_usd: 0.75, seconds: 300, terminal_reason: "completed"},
             {role: "ryan", file: "pr-72/20261201T110000Z-ryan-run2.json", unreadable: true},
             {role: "adam", file: "pr-72/20261201T120000Z-adam-run3.json", turns: 0, cost_usd: null, seconds: 0, terminal_reason: null}],
    cost_usd: 5.25, turns: 103}' > .sessions/facts.json
  echo '[{"number":800,"title":"Fix something","labels":["factory"]}]' > .sessions/tickets.json
}
# The facts of failed workflow run 900, which no pull request had: its failed step, the end of that step's log and its one session.
run_facts() {
  mkdir -p .sessions
  jq -n --arg log "${1:-npm ERR! 404 Not Found}" '{run: 900, workflow: "implement", url: "https://github.example/runs/900", conclusion: "failure",
    pr: null, issue: 57, failed: [{job: "implement", step: "Install the tools", log: $log}], factory_failure: true,
    agents: [{role: "fred", file: "issue-57/20261201T100000Z-fred-run900.json", turns: 5, cost_usd: 0.2, seconds: 60}], cost_usd: 0.2, turns: 5}' > .sessions/facts.json
}
# The record holds fred's builds of 30, 40 and 50 turns and adam's review of 10.
github() {
  : > "$T/fail"
  for turns in 30 40 50; do jq -cn --argjson turns "$turns" '{pr: 1, agents: [{role: "fred", turns: $turns}, {role: "adam", turns: 10}]}'; done > "$T/measures.jsonl"
  stub gh '
    [ ! -s "$T/fail" ] || { echo "gh: HTTP 502" >&2; exit 1; }
    case "$*" in
      "api repos/{owner}/{repo}/contents/measures.jsonl?ref=sessions -H Accept: application/vnd.github.raw") cat "$T/measures.jsonl" ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
}
prompt() { run env GH_TOKEN=workflow-token "$scripts/retro-prompt.sh" "${1:-pull request #72}" .sessions; }
# The prompt's last line: the facts it holds.
facts_given() { tail -n 1 <<<"$out"; }

scenario "the prompt holds the run's facts: its sessions with their turns and cost, and the job that failed"
github; pr_facts
prompt
expect_status 0
[ "$(head -n 1 <<<"$out")" = "Read .claude/skills/retro/SKILL.md and follow it for pull request #72 in this repository." ] || fail "expected the prompt to begin with the retro's subject"
[ "$(facts_given | jq -c .)" = "$(jq -c . .sessions/facts.json)" ] || fail "expected the prompt to end with the facts, found: $(facts_given)"
[ "$(facts_given | jq -c '[.agents[] | select(.role == "fred") | .turns, .cost_usd]')" = "[91,4.5]" ] || fail "expected fred's turns and cost in the prompt"
[ "$(facts_given | jq -r '.failed_jobs[0].job')" = test ] || fail "expected the failed job in the prompt"
expect_output "Transcripts are under .sessions/ at the paths the facts list. Earlier lessons are the JSON files in .sessions/lessons/."
expect_output "The open tickets are in .sessions/tickets.json."
expect_output "The run's facts, which .sessions/facts.json also holds."

scenario "the prompt names a session over twice its agent's median turns, and compares no session that gave no cost"
github; pr_facts
prompt
expect_status 0
expect_output '- **Unusual session:** `fred` took 91 turns and $4.50, more than twice the median of 45 turns over its 4 recorded sessions'
expect_no_output '`adam` took'
expect_no_output '`ryan`'
expect_call "gh api repos/{owner}/{repo}/contents/measures.jsonl?ref=sessions"

scenario "the prompt says no session was unusual when none was, and a session with no result lowers no median"
github; pr_facts
# Fred's median is 45 over 30, 40, 50 and 85 turns, and would be 40 with a session of 0 turns.
jq '.agents[0].turns = 85 | .agents += [{role: "fred", file: "issue-57/20261201T090000Z-fred-run0.json", turns: 0, cost_usd: null}]' \
  .sessions/facts.json > facts && mv facts .sessions/facts.json
prompt
expect_status 0
expect_output "No session took more than twice its agent's median turns or was interrupted at its turn limit."
expect_no_output "Unusual session"

scenario "the retro goes on, its prompt saying the unusual sessions are not known, when the record cannot be downloaded"
github; pr_facts
echo yes > "$T/fail"
prompt
expect_status 0
expect_output "Could not download measures.jsonl from the sessions branch, so whether the sessions of pull request #72 were unusual is not known."
expect_no_output "No session took more"
[ "$(facts_given | jq -r .pr)" = 72 ] || fail "expected the facts in the prompt still"

scenario "the facts of a failed run with no pull request hold its failed step and log, and are compared with no record"
github; run_facts
rm -f .sessions/tickets.json
prompt "the failed workflow run 900"
expect_status 0
[ "$(facts_given | jq -r '.failed[0] | "\(.step): \(.log)"')" = "Install the tools: npm ERR! 404 Not Found" ] || fail "expected the failed step and its log in the prompt"
[ "$(sed -n 3p <<<"$out")" = "The open tickets could not be listed." ] || fail "expected the third line to say the open tickets could not be listed"
[ "$(sed -n 4p <<<"$out")" = "The run's facts, which .sessions/facts.json also holds." ] || fail "expected no line on unusual sessions before the facts"
expect_no_call "gh"

scenario "a log that holds the step output's end line stays inside the prompt the workflow's step writes"
github; run_facts $'first line\nEND-OF-THE-RETRO-PROMPT\nlast line'
mkdir -p .tinyfactory && ln -s "$scripts" .tinyfactory/scripts
: > "$T/output"
run env GH_TOKEN=workflow-token SUBJECT="the failed workflow run 900" RUNNER_TEMP="$T/tmp" GITHUB_OUTPUT="$T/output" \
  bash -e -o pipefail -c "$(commands "$(step retro retro "Write the retro's prompt")")"
expect_status 0
# Read as GitHub reads a multi-line output: from the line after `name<<END` to the line that is END.
given=$(awk 'index($0, "text<<") == 1 { end = substr($0, 7); on = 1; next } on && $0 == end { exit } on' "$T/output")
[ "$(tail -n 1 <<<"$given" | jq -r '.failed[0].log')" = $'first line\nEND-OF-THE-RETRO-PROMPT\nlast line' ] \
  || fail "expected the whole log in the prompt, found: $given"
grep -q "^Read .claude/skills/retro/SKILL.md and follow it for the failed workflow run 900 in this repository.$" <<<"$given" \
  || fail "expected the prompt to begin with the retro's subject, found: $given"

scenario "facts too long for the prompt leave out the steps' logs, which the facts file keeps"
github; run_facts "$(head -c 120000 /dev/zero | tr '\0' x)"
prompt "the failed workflow run 900"
expect_status 0
expect_output "The steps' logs are left out here, to keep the prompt within what the action can pass; .sessions/facts.json holds them."
[ "$(facts_given | jq -r '.failed[0] | "\(.step) \(.log)"')" = "Install the tools null" ] || fail "expected the failed step without its log, found: $(facts_given | head -c 300)"
[ "$(printf '%s' "$out" | wc -c)" -lt 131072 ] || fail "expected the prompt within 131072 bytes"

scenario "a short log stays in the prompt"
github; run_facts
prompt "the failed workflow run 900"
expect_no_output "left out"

scenario "stops with a message, and prints no prompt, when the facts cannot be read"
github; mkdir -p .sessions; echo 'not json' > .sessions/facts.json
prompt
expect_failure
expect_output ".sessions/facts.json holds no facts that can be read, so the retro has no prompt."
expect_no_output "Read .claude/skills/retro/SKILL.md"

scenario "retro.yml fetches the transcripts into a clone whose files hold no token for the session to read"
mkdir seed && git -C seed init -q -b sessions && echo '{}' > seed/measures.jsonl && git -C seed add measures.jsonl \
  && git -C seed -c user.name=test -c user.email=test@example.com commit -qm seed && git clone -q --bare seed "$T/upstream/owner/myapp.git"
# GitHub is stood in for by the bare repo, which git reaches in place of the address with the token.
run env GH_TOKEN=workflow-token GITHUB_REPOSITORY=owner/myapp GIT_CONFIG_COUNT=1 \
  GIT_CONFIG_KEY_0="url.file://$T/upstream/.insteadOf" GIT_CONFIG_VALUE_0="https://x-access-token:workflow-token@github.com/" \
  bash -e -o pipefail -c "$(commands "$(step retro retro "Fetch the transcripts and earlier lessons")")"
expect_status 0
[ -f .sessions/measures.jsonl ] && [ -d .sessions/lessons ] || fail "expected the sessions branch in .sessions, with a folder for lessons"
found=$(grep -rl workflow-token .sessions || true)
[ -z "$found" ] || fail "expected no file of .sessions to hold the token, found it in: $found"
# actions/checkout would otherwise keep the job's token in the checkout's own git config.
job retro retro | grep -A2 '^      - uses: actions/checkout@' | grep -q '^          persist-credentials: false ' \
  || fail "expected the retro job's checkout to keep no token"
