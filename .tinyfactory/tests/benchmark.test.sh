#!/usr/bin/env bash
# Tests for benchmark.sh, on a repo of its own, an origin that holds its pull requests, and a stub for the model.
. "$(dirname "$0")/helpers.sh"
. "$(dirname "$0")/sessions-remote.sh"

# A repo whose origin holds `main` and pull request #7, one commit ahead of it, and a ci.yml with the reviewers' job.
# The stub for claude answers one session for both from $T/both, Adam from $T/adam and Ryan from $T/ryan, and notes
# the commit it was run in, the commits it can reach, the refs it holds and the system prompt it was given.
repo() {
  git init -q -b main .
  mkdir -p .tinyfactory/workflows .tinyfactory/benchmark .claude/skills/review-architecture .claude/skills/review-code
  echo "Adam's skill." > .claude/skills/review-architecture/SKILL.md
  echo "Ryan's skill." > .claude/skills/review-code/SKILL.md
  cat > .tinyfactory/workflows/ci.yml <<'CI'
# Checks.
jobs:
  checks:
    env:
      ADAM_SCHEMA: '{"for":"nobody"}'
    steps:
      - run: echo --max-turns 5 --allowedTools "Read"
  review:
    steps:
      - env:
          # Why.
          ADAM_SCHEMA: '{"kinds":["design"]}'
          RYAN_SCHEMA: '{"kinds":["bug"]}'
          ADAM_PROMPT: |
            You are Adam. Follow the review-architecture skill in your system prompt to review pull request #${{ github.event.pull_request.number }} in this repository.

            ${{ steps.scope-adam.outputs.brief }}
          RYAN_PROMPT: |
            You are Ryan. Follow the review-code skill in your system prompt to review pull request #${{ github.event.pull_request.number }} in this repository.
        run: |
          .tinyfactory/scripts/review.sh "$PR" adam ryan -- \
            --model claude-fable-5-2 --effort medium --max-turns ${{ steps.carry-adam.outputs.carried != 'true' && steps.ryan.outputs.reviews == 'true' && 70 || 40 }} \
            --tools "Read,Glob,Bash" \
            --allowedTools "Read,Glob,Bash(gh pr view:*),Bash(gh issue view:*),Bash(git diff:*),Bash(git log:*)"
CI
  git add . && git commit -q -m "main"
  base=$(git rev-parse HEAD)
  git init -q --bare "$T/origin"
  git remote add origin "$T/origin"
  git push -q origin main
  pull_request 7
  git fetch -q origin
  a_case 7 '{"problem": "The query has no time limit", "files": ["src/health.ts"], "pattern": "time limit|hangs"}'
  answer adam 1.00 60000
  answer ryan 0.50 80000
  both 2.00 90000 '[]' '[]'
  echo "2.1.330 (Claude Code)" > "$T/version"
  stub claude '
    if [ "$1" = --version ]; then cat "$T/version"; exit; fi
    git rev-parse HEAD >> "$T/heads"
    git log --all --format=%s >> "$T/reachable"
    git for-each-ref >> "$T/refs"
    given="$*"
    while [ $# -gt 0 ]; do [ "$1" != --append-system-prompt-file ] || cat "$2" >> "$T/system"; shift; done
    case "$given" in
      *"One session gives both reviews"*) cat "$T/both" ;;
      *"You are Adam."*) cat "$T/adam" ;; *"You are Ryan."*) cat "$T/ryan" ;; *) exit 1 ;;
    esac'
}
# pull_request <number>: a commit only origin's refs/pull/<number>/head holds; sets $commit.
pull_request() {
  git checkout -q --detach main
  echo "$1" > change.txt
  git add change.txt && git commit -q -m "pull request $1"
  commit=$(git rev-parse HEAD)
  git push -q origin "HEAD:refs/pull/$1/head"
  git checkout -q main
}
# a_case <pull request> <problem>...: its case, at $commit.
a_case() {
  local pr="$1"
  shift
  printf '%s\n' "$@" | jq -s --arg commit "$commit" \
    '{commit: $commit, ticket: {title: "Connect the database", body: "The health check reports the database."}, problems: .}' \
    > ".tinyfactory/benchmark/$pr.json"
}
# answer <adam or ryan> <cost> <milliseconds> [finding]...: what that reviewer's session prints.
answer() {
  local who="$1" cost="$2" ms="$3"
  shift 3
  printf '%s\n' "$@" | jq -sc --argjson cost "$cost" --argjson ms "$ms" \
    '{is_error: false, total_cost_usd: $cost, duration_ms: $ms, num_turns: 9, structured_output: {findings: ., assumptions: []}}' > "$T/$who"
}
# both <cost> <milliseconds> <Adam's findings> <Ryan's findings>: what one session for both reviewers prints.
both() {
  jq -nc --argjson cost "$1" --argjson ms "$2" --argjson adam "$3" --argjson ryan "$4" \
    '{is_error: false, total_cost_usd: $cost, duration_ms: $ms, num_turns: 12, structured_output: {adam: {findings: $adam}, ryan: {findings: $ryan}}}' > "$T/both"
}
finding() {  # finding <file> <problem> [fix]
  jq -nc --arg file "$1" --arg problem "$2" --arg fix "${3:-Change it.}" '{file: $file, line: 9, kind: "bug", problem: $problem, fix: $fix}'
}
at() {  # at <line> <finding>: the finding, at that line.
  jq -c --argjson line "$1" '.line = $line' <<<"$2"
}
benchmark() { run "$scripts/benchmark.sh" "${1-claude-fable-5-2}" "${2-medium}" "${3-two-sessions}" "${4-both}" past "${5-all}"; }
# Nothing the script made is left: its checkouts are in the temporary folder.
expect_nothing_left() {
  [ -z "$(ls -A "$T/tmp")" ] || fail "expected nothing left in the temporary folder"
}

scenario "found: a finding names the problem's file and matches the case's pattern, and counts for its reviewer alone"
repo
answer ryan 0.50 80000 "$(finding src/health.ts "The query has no time limit, so the check never ends.")"
benchmark
expect_status 0
expect_output "| Pull request | Known problem | Adam | Ryan |"
expect_output "| #7 | The query has no time limit | missed | found |"
expect_output "claude-fable-5-2, effort medium, two-sessions, 1 past case: 1 of 1 known problems found by either reviewer"
expect_output "| Adam | 0 | 1 |"
expect_output "| Ryan | 1 | 0 |"
expect_nothing_left

scenario "missed: the finding matches the pattern and names another file"
repo
answer ryan 0.50 80000 "$(finding src/route.ts "The query has no time limit, so the check never ends.")"
benchmark
expect_status 0
expect_output "| #7 | The query has no time limit | missed | missed |"
expect_output "0 of 1 known problems found by either reviewer"

scenario "missed: the finding names the file and does not match the pattern"
repo
answer ryan 0.50 80000 "$(finding src/health.ts "The query is not parameterised.")"
benchmark
expect_status 0
expect_output "| #7 | The query has no time limit | missed | missed |"

scenario "missed: no reviewer has a finding"
repo
benchmark
expect_status 0
expect_output "| #7 | The query has no time limit | missed | missed |"

scenario "found: by Adam alone, in the fix's words over two lines, in capitals, with ./ before the file"
repo
a_case 7 '{"problem": "The query has no time limit", "files": ["src/health.ts"], "pattern": "time limit|query.*hangs"}'
answer adam 1.00 60000 "$(finding ./src/health.ts "The database may be slow." "Stop a query
that HANGS.")"
benchmark
expect_status 0
expect_output "| #7 | The query has no time limit | found | missed |"
expect_output "| Adam | 1 | 0 |"
expect_output "| Ryan | 0 | 1 |"

scenario "found: in the second of a problem's files"
repo
a_case 7 '{"problem": "A heading stops the round", "files": ["collect.sh", "needs.sh"], "pattern": "heading"}'
answer adam 1.00 60000 "$(finding needs.sh "The new heading makes it answer false.")"
benchmark
expect_output "| #7 | A heading stops the round | found | missed |"

scenario "two problems in one case and a second case: a row each, and each judged by its own pattern and its own case's findings"
repo
a_case 7 '{"problem": "An unused export", "files": ["src/out.ts"], "pattern": "export"}' \
  '{"problem": "A relative address throws", "files": ["src/out.ts"], "pattern": "relative"}'
pull_request 12
a_case 12 '{"problem": "A second unused export", "files": ["src/out.ts"], "pattern": "export"}'
answer ryan 0.50 80000 "$(finding src/out.ts "LIMIT is exported and nothing imports it.")"
stub claude '
  case "$*" in *"pull request #12 "*) cat "$T/adam" ;; *"You are Adam."*) cat "$T/adam" ;; *) cat "$T/ryan" ;; esac'
benchmark
expect_status 0
[ "$(grep -c '^| #' <<<"$out")" = 3 ] || fail "expected three rows"
expect_output "| #7 | An unused export | missed | found |"
expect_output "| #7 | A relative address throws | missed | missed |"
expect_output "| #12 | A second unused export | missed | missed |"
expect_output "1 of 3 known problems found by either reviewer, \$3.50 in all."
expect_output "2 past cases: 1 of 3"
expect_output "| Adam | 0 | 3 |"
expect_output "| Ryan | 1 | 2 |"
expect_output "| Adam | \$1.00 | 60 s | 9 | \$2.00 |"
expect_output "| Ryan | \$0.75 | 70 s | 9 | \$1.50 |"

scenario "unmatched: a finding that matches no known problem of its own case is counted for its reviewer, and one that matches is not"
repo
a_case 7 '{"problem": "An unused export", "files": ["src/out.ts"], "pattern": "export"}' \
  '{"problem": "A relative address throws", "files": ["src/out.ts"], "pattern": "relative"}'
pull_request 12
a_case 12 '{"problem": "The route has no test", "files": ["src/route.ts"], "pattern": "test"}'
stub claude '
  case "$*" in
    *"You are Adam."*"pull request #7 "*) cat "$T/adam" ;;
    *"You are Ryan."*"pull request #7 "*) cat "$T/ryan" ;;
    *"You are Adam."*) cat "$T/adam12" ;;
    *) cat "$T/ryan12" ;;
  esac'
answer adam 1.00 60000 "$(finding src/out.ts "A relative address throws.")" "$(finding src/out.ts "The name is unclear.")"
answer ryan 0.50 80000 "$(finding src/out.ts "LIMIT is exported and nothing imports it.")"
cp "$T/adam" "$T/adam12"
answer ryan12 0.50 80000 "$(finding src/out.ts "LIMIT is exported and nothing imports it.")" "$(finding src/route.ts "The route has no test.")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both past all "$T/line"
expect_status 0
expect_output "| Adam | 1 | 2 | 3 |"
expect_output "| Ryan | 2 | 1 | 1 |"
[ "$(jq -c '.reviewers | map([.reviewer, .unmatched])' "$T/line")" = '[["Adam",3],["Ryan",1]]' ] \
  || fail "expected Adam's three unmatched findings and Ryan's one, found: $(cat "$T/line")"
[ "$(jq -c '.unmatched_findings | map([.pr, .reviewer, .file, .problem, .fix])' "$T/line")" = '[[7,"Adam","src/out.ts","The name is unclear.","Change it."],[12,"Adam","src/out.ts","A relative address throws.","Change it."],[12,"Adam","src/out.ts","The name is unclear.","Change it."],[12,"Ryan","src/out.ts","LIMIT is exported and nothing imports it.","Change it."]]' ] \
  || fail "expected the four unmatched findings with their pull request and reviewer, found: $(jq -c .unmatched_findings "$T/line")"
expect_nothing_left

scenario "unmatched: no finding matches no known problem: each reviewer's count is 0, and the line holds no finding"
repo
answer ryan 0.50 80000 "$(finding src/health.ts "The query has no time limit.")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both past all "$T/line"
expect_status 0
expect_output "| Adam | 0 | 1 | 0 |"
expect_output "| Ryan | 1 | 0 | 0 |"
[ "$(jq -c '[(.reviewers | map(.unmatched)), .unmatched_findings]' "$T/line")" = '[[0,0],[]]' ] \
  || fail "expected no unmatched finding, found: $(cat "$T/line")"

scenario "unmatched in one session for both reviewers: each finding counts for the reviewer it was given as"
repo
both 2.00 90000 "[$(finding src/health.ts "The query has no time limit.")]" "[$(finding src/health.ts "The query is not parameterised.")]"
run "$scripts/benchmark.sh" claude-fable-5-2 medium one-session both past all "$T/line"
expect_status 0
expect_output "| Adam | 1 | 0 | 0 |"
expect_output "| Ryan | 0 | 1 | 1 |"
[ "$(jq -c '.unmatched_findings | map([.pr, .reviewer, .problem])' "$T/line")" = '[[7,"Ryan","The query is not parameterised."]]' ] \
  || fail "expected Ryan's finding alone, found: $(jq -c .unmatched_findings "$T/line")"

scenario "the cost, time and turns: each session's mean and total, and the cost of every session"
repo
jq -c '.num_turns = 1' "$T/ryan" > "$T/answer" && mv "$T/answer" "$T/ryan"
benchmark claude-opus-5-5 high
expect_output "claude-opus-5-5, effort high, two-sessions, 1 past case: 0 of 1 known problems found by either reviewer, \$1.50 in all."
expect_output "| Reviewer | Found | Missed | Matching no known problem |"
expect_output "| Adam | 0 | 1 |"
expect_output "| Session | Cost a session | Time a session | Turns a session | Cost in all |"
expect_output "| Adam | \$1.00 | 60 s | 9 | \$1.00 |"
expect_output "| Ryan | \$0.50 | 80 s | 1 | \$0.50 |"

scenario "each reviewer is given the model, the effort, the commit checked out, the ticket and the diff from its base"
repo
benchmark claude-opus-5-5 high
expect_status 0
[ "$(cat "$T/heads")" = "$commit"$'\n'"$commit" ] || fail "expected both reviews to run in a checkout of the case's commit"
expect_call "The diff, as \`git diff $base HEAD\` prints it, is between the lines"
expect_call "----- begin diff -----
diff --git a/change.txt b/change.txt"
expect_call "+7
----- end diff -----"
expect_call "The file change.txt, as the commit has it, is between the lines \`----- begin file -----\` and \`----- end file -----\`.

----- begin file -----
7
----- end file -----"
expect_no_call "too long"
expect_call "# Connect the database"
expect_call "The health check reports the database."
expect_call "--model claude-opus-5-5 --effort high --max-turns"

scenario "each reviewer is given its own prompt and format, its skill in its system prompt, and the review job's turn limit, from ci.yml; Ryan has its tools less gh, and Adam, whose diff fits, none"
repo
benchmark
expect_status 0
expect_call "claude -p You are Adam. Follow the review-architecture skill in your system prompt to review pull request #7 in this repository."
expect_call "claude -p You are Ryan. Follow the review-code skill in your system prompt to review pull request #7 in this repository."
expect_call '--max-turns 40 --tools  --append-system-prompt-file .claude/skills/review-architecture/SKILL.md'
expect_call '--max-turns 40 --tools Read,Glob,Bash --allowedTools Read,Glob,Bash(git diff:*),Bash(git log:*) --disallowedTools Bash(gh:*) --append-system-prompt-file .claude/skills/review-code/SKILL.md'
expect_call '--json-schema {"kinds":["design"]} --output-format json'
expect_call '--json-schema {"kinds":["bug"]} --output-format json'
expect_no_call "nobody"
expect_no_call "steps.scope"
expect_no_call "max-turns 5"

scenario "a diff that does not fit in the prompt beside the ticket: the prompt says how to print it instead, and gives each changed file that fits"
repo
rm .tinyfactory/benchmark/7.json
git checkout -q --detach main
head -c 100000 /dev/zero | tr '\0' a > big.txt
echo small > small.txt
git add big.txt small.txt && git commit -q -m "pull request 12"
commit=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/pull/12/head"
git checkout -q main
a_case 12 '{"problem": "A problem", "files": ["big.txt"], "pattern": "a"}'
benchmark
expect_status 0
expect_call "The diff is too long for this prompt: run \`git diff $base HEAD\`."
expect_no_call "begin diff"
expect_call "The file big.txt does not fit in this prompt: read it in the checkout."
expect_call "----- begin file -----
small
----- end file -----"
expect_call '--tools Read,Glob,Bash --allowedTools Read,Glob,Bash(git diff:*),Bash(git log:*) --disallowedTools Bash(gh:*) --append-system-prompt-file .claude/skills/review-architecture/SKILL.md'
expect_no_call "--tools  "

scenario "no-tools and a diff that does not fit in the prompt: the case is left out of the counts, and no session reviews it"
repo
git checkout -q --detach main
head -c 100000 /dev/zero | tr '\0' a > big.txt
git add big.txt && git commit -q -m "pull request 12"
commit=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/pull/12/head"
git checkout -q main
a_case 12 '{"problem": "A big problem", "files": ["big.txt"], "pattern": "a"}'
benchmark claude-fable-5-2 medium no-tools
expect_status 0
expect_output "| #12 | A big problem | left out | left out |"
expect_output "no-tools, 1 past case and 1 left out, whose diff does not fit in the prompt: 0 of 1 known problems found by either reviewer, \$1.50 in all."
expect_calls 2 "claude -p"
expect_no_call "pull request #12"
expect_nothing_left
rm .tinyfactory/benchmark/7.json
benchmark claude-fable-5-2 medium no-tools
expect_status 0
expect_output "no-tools, 0 past cases and 1 left out, whose diff does not fit in the prompt: 0 of 0 known problems found by either reviewer, \$0.00 in all."

scenario "a number of cases: the first that many by pull request number, and the same ones in two runs"
repo
rm .tinyfactory/benchmark/7.json
for pr in 101 7 8 9 10 11 12 13 14 15 16 100; do
  pull_request "$pr"
  a_case "$pr" '{"problem": "A problem", "files": ["a.sh"], "pattern": "a"}'
done
benchmark claude-fable-5-2 medium two-sessions both 10
expect_status 0
expect_output "two-sessions, 10 past cases:"
first=$(grep -o 'review pull request #[0-9]*' "$T/calls" | sed 's/.*#//' | sort -un | paste -s -d ' ' -)
[ "$first" = "7 8 9 10 11 12 13 14 15 16" ] || fail "expected the first 10 cases by number to be reviewed, not: $first"
[ "$(grep -c '^| #' <<<"$out")" = 10 ] || fail "expected a row for each of the 10 cases"
: > "$T/calls"
benchmark claude-fable-5-2 medium two-sessions both 10
second=$(grep -o 'review pull request #[0-9]*' "$T/calls" | sed 's/.*#//' | sort -un | paste -s -d ' ' -)
[ "$second" = "$first" ] || fail "expected the second run to review the same 10 cases, not: $second"
benchmark claude-fable-5-2 medium two-sessions both 50
expect_status 0
expect_output "two-sessions, 12 past cases:"

scenario "two-sessions: a session for each reviewer, with the review job's turn limit, Ryan's with its tools less gh and Adam's, as review.sh starts it for a diff that fits, with none"
repo
benchmark claude-fable-5-2 medium two-sessions
expect_status 0
expect_calls 2 "claude -p"
expect_calls 1 "--max-turns 40 --tools Read,Glob,Bash --allowedTools Read,Glob,Bash(git diff:*),Bash(git log:*) --disallowedTools Bash(gh:*) --append-system-prompt-file .claude/skills/review-code/SKILL.md"
expect_calls 1 "--max-turns 40 --tools  --append-system-prompt-file .claude/skills/review-architecture/SKILL.md"

scenario "no-tools: a session for each reviewer, with no tools, and its cost and turns"
repo
answer adam 0.20 10000 "$(finding src/health.ts "The query has no time limit.")"
jq -c '.num_turns = 1' "$T/adam" > "$T/answer" && mv "$T/answer" "$T/adam"
benchmark claude-fable-5-2 medium no-tools
expect_status 0
expect_calls 2 "claude -p"
expect_calls 2 "--max-turns 40 --tools  --append-system-prompt-file"
expect_no_call "allowedTools"
expect_output "no-tools, 1 past case: 1 of 1 known problems found by either reviewer, \$0.70 in all."
expect_output "| #7 | The query has no time limit | found | missed |"
expect_output "| Adam | \$0.20 | 10 s | 1 | \$0.20 |"

scenario "one-session: one session holds both reviewers' skills, prompts and formats, and gives each its findings"
repo
both 2.00 90000 "[$(finding src/health.ts "The query has no time limit.")]" '[]'
benchmark claude-fable-5-2 medium one-session
expect_status 0
expect_calls 1 "claude -p"
expect_call "claude -p One session gives both reviews: Adam's findings go in adam, and Ryan's in ryan.

You are Adam. Follow the review-architecture skill in your system prompt to review pull request #7 in this repository.

You are Ryan. Follow the review-code skill in your system prompt to review pull request #7 in this repository.

This pull request is a replay"
expect_call "--max-turns 70 --tools Read,Glob,Bash --allowedTools Read,Glob,Bash(git diff:*),Bash(git log:*) --disallowedTools Bash(gh:*) --append-system-prompt-file"
[ "$(cat "$T/system")" = "Adam's skill."$'\n\n'"Ryan's skill." ] || fail "expected the system prompt to hold both skills, not: $(cat "$T/system")"
expect_call '--json-schema {"type":"object","properties":{"adam":{"kinds":["design"]},"ryan":{"kinds":["bug"]}},"required":["adam","ryan"],"additionalProperties":false}'
expect_output "one-session, 1 past case: 1 of 1 known problems found by either reviewer, \$2.00 in all."
expect_output "| #7 | The query has no time limit | found | missed |"
expect_output "| Adam | 1 | 0 |"
expect_output "| Adam and Ryan | \$2.00 | 90 s | 12 | \$2.00 |"
expect_no_output "| Adam | \$"
expect_nothing_left

scenario "one-session answers with no findings for one reviewer: that reviewer's review is cut short, and the other's counts"
repo
echo '{"is_error":false,"total_cost_usd":1,"duration_ms":9,"num_turns":3,"structured_output":{"adam":{"findings":[]}}}' > "$T/both"
benchmark claude-fable-5-2 medium one-session
expect_status 0
expect_output "| #7 | The query has no time limit | missed | cut short |"
expect_output "| Adam | 0 | 1 | 0 | 0 |"
expect_output "| Ryan | 0 | 0 | 0 | 1 |"
expect_nothing_left

scenario "one-session, and the case's commit holds no skill of a reviewer: stops before its review"
repo
git checkout -q --detach main
git rm -q .claude/skills/review-code/SKILL.md && git commit -q -m "pull request 12"
commit=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/pull/12/head"
git checkout -q main
rm .tinyfactory/benchmark/7.json
a_case 12 '{"problem": "A problem", "files": ["a.sh"], "pattern": "a"}'
benchmark claude-fable-5-2 medium one-session
expect_failure
expect_output "The commit of .tinyfactory/benchmark/12.json holds no .claude/skills/review-architecture/SKILL.md or no .claude/skills/review-code/SKILL.md"
expect_no_call "claude"
expect_nothing_left

scenario "adam alone: starts no session for Ryan, and prints only Adam's columns, rows and session"
repo
answer adam 1.00 60000 "$(finding src/health.ts "The query has no time limit.")"
answer ryan 0.50 80000 "$(finding src/health.ts "The query has no time limit.")"
benchmark claude-fable-5-2 medium two-sessions adam
expect_status 0
expect_calls 1 "claude -p"
expect_call "claude -p You are Adam."
expect_no_call "You are Ryan."
grep -qx '| Pull request | Known problem | Adam |' <<<"$out" || fail "expected a column for Adam alone"
grep -qx '|---|---|---|' <<<"$out" || fail "expected the header's rule to have three columns"
grep -qx '| #7 | The query has no time limit | found |' <<<"$out" || fail "expected the row to hold Adam's result alone"
expect_output "two-sessions, 1 past case: 1 of 1 known problems found by Adam, \$1.00 in all."
expect_output "| Adam | 1 | 0 |"
expect_output "| Adam | \$1.00 | 60 s | 9 | \$1.00 |"
expect_no_output "Ryan"
expect_nothing_left

scenario "ryan alone with no tools: starts no session for Adam, and a case left out has Ryan's column alone"
repo
git checkout -q --detach main
head -c 100000 /dev/zero | tr '\0' a > big.txt
git add big.txt && git commit -q -m "pull request 12"
commit=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/pull/12/head"
git checkout -q main
a_case 12 '{"problem": "A big problem", "files": ["big.txt"], "pattern": "a"}'
benchmark claude-fable-5-2 medium no-tools ryan
expect_status 0
expect_calls 1 "claude -p"
expect_no_call "You are Adam."
grep -qx '| #7 | The query has no time limit | missed |' <<<"$out" || fail "expected the row to hold Ryan's result alone"
grep -qx '| #12 | A big problem | left out |' <<<"$out" || fail "expected the case left out to have Ryan's column alone"
expect_output "0 of 1 known problems found by Ryan, \$0.50 in all."
expect_no_output "Adam"

scenario "one-session and one reviewer: rejects before any review"
repo
for alone in adam ryan; do
  benchmark claude-fable-5-2 medium one-session "$alone"
  expect_failure
  expect_output "one-session is one session for both reviewers, so it cannot review with $alone alone"
done
expect_no_call "claude"

scenario "a review cannot reach what merged after the case's commit: the later commit on main, or any ref"
repo
echo "fixed" > fix.txt
git add fix.txt && git commit -q -m "fix: give the query a time limit"
git push -q origin main
git fetch -q origin
benchmark
expect_status 0
[ "$(sort -u "$T/reachable")" = "main"$'\n'"pull request 7" ] || fail "expected a review to reach only the case's commit and its history, not: $(sort -u "$T/reachable")"
[ ! -s "$T/refs" ] || fail "expected the review's repository to hold no ref, not: $(cat "$T/refs")"
expect_nothing_left

scenario "the model's CLI fails: stops and says which review, with nothing left behind"
repo
stub claude 'echo "API error" >&2; exit 1'
benchmark
expect_failure
expect_output "Adam's review of pull request #7 printed no result, so the benchmark stopped"
expect_output "API error"
expect_no_output "known problems found"
expect_no_output "| #7 |"
expect_nothing_left

# cut_short <cost>: what a session that reached its turn limit prints.
cut_short() {
  echo "{\"is_error\":true,\"subtype\":\"error_max_turns\",\"total_cost_usd\":$1,\"duration_ms\":9000,\"num_turns\":41}"
}

scenario "a review is cut short at its turn limit in the second of three cases: the run carries on, the row says cut short, and its cost and turns count"
repo
answer ryan 0.50 80000 "$(finding src/out.ts "LIMIT is exported and nothing imports it.")"
for pr in 8 9; do
  pull_request "$pr"
  a_case "$pr" '{"problem": "An unused export", "files": ["src/out.ts"], "pattern": "export"}'
done
cut_short 2.34 > "$T/short"
stub claude '
  if [ "$1" = --version ]; then cat "$T/version"; exit; fi
  case "$*" in
    *"You are Ryan."*"pull request #8 "*) cat "$T/short"; exit 1 ;;
    *"You are Adam."*) cat "$T/adam" ;; *) cat "$T/ryan" ;;
  esac'
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both past all "$T/line"
expect_status 0
expect_output "| #7 | The query has no time limit | missed | missed |"
expect_output "| #8 | An unused export | missed | cut short |"
expect_output "| #9 | An unused export | missed | found |"
expect_output "3 past cases: 1 of 3 known problems found by either reviewer, \$6.34 in all."
expect_output "| Reviewer | Found | Missed | Matching no known problem | Cut short |"
expect_output "| Adam | 0 | 3 | 0 | 0 |"
expect_output "| Ryan | 1 | 1 | 1 | 1 |"
expect_output "| Ryan | \$1.11 | 56 s | 19.7 | \$3.34 |"
[ "$(jq -c '[.reviewers, .sessions]' "$T/line")" = '[[{"reviewer":"Adam","found":0,"missed":3,"unmatched":0,"cut_short":0},{"reviewer":"Ryan","found":1,"missed":1,"unmatched":1,"cut_short":1}],[{"session":"Adam","cost":3,"turns":27},{"session":"Ryan","cost":3.34,"turns":59}]]' ] \
  || fail "expected Ryan's review cut short, and its cost and turns, in the line, found: $(cat "$T/line")"
expect_nothing_left

scenario "a review answers with no list of findings, though its session did not fail: it is cut short"
repo
echo '{"is_error":false,"total_cost_usd":1,"duration_ms":9,"num_turns":2,"result":"Looks good."}' > "$T/ryan"
benchmark
expect_status 0
expect_output "| #7 | The query has no time limit | missed | cut short |"
expect_output "| Ryan | 0 | 0 | 0 | 1 |"

scenario "every reviewer is cut short on a case: its problem counts in neither the found nor the known problems"
repo
pull_request 8
a_case 8 '{"problem": "An unused export", "files": ["src/out.ts"], "pattern": "export"}'
cut_short 2.34 > "$T/short"
stub claude '
  if [ "$1" = --version ]; then cat "$T/version"; exit; fi
  case "$*" in *"pull request #8 "*) cat "$T/short"; exit 1 ;; *) cat "$T/ryan" ;; esac'
benchmark claude-fable-5-2 medium two-sessions ryan
expect_status 0
expect_output "| #8 | An unused export | cut short |"
expect_output "2 past cases: 0 of 1 known problems found by Ryan,"
expect_output "| Ryan | 0 | 1 | 0 | 1 |"

scenario "every review is cut short: fails and says so after printing the tables, and writes no line"
repo
pull_request 12
a_case 12 '{"problem": "A second problem", "files": ["src/out.ts"], "pattern": "export"}'
cut_short 2.34 > "$T/adam"
cut_short 1.00 > "$T/ryan"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both past all "$T/line"
expect_failure
expect_calls 4 "claude -p"
expect_output "Every review was cut short, so the run measured nothing and writes no line"
expect_output "| #12 | A second problem | cut short | cut short |"
expect_output "| Adam | 0 | 0 | 0 | 2 |"
expect_output "\$6.68 in all."
[ ! -e "$T/line" ] || fail "expected no line, found: $(cat "$T/line")"
expect_nothing_left
cut_short 2.00 > "$T/both"
benchmark claude-fable-5-2 medium one-session
expect_failure
expect_output "Every review was cut short"

scenario "a later case's review fails: the rows of the cases before it stand"
repo
pull_request 12
a_case 12 '{"problem": "A second problem", "files": ["src/out.ts"], "pattern": "export"}'
stub claude 'case "$*" in *"pull request #12 "*) exit 1 ;; *) cat "$T/adam" ;; esac'
benchmark
expect_failure
expect_output "| #7 | The query has no time limit | missed | missed |"
expect_output "Adam's review of pull request #12 printed no result"
expect_no_output "| #12 |"
expect_nothing_left

scenario "origin does not hold a case's pull request: stops before any review"
repo
commit_of_7="$commit"
pull_request 12
commit="$commit_of_7"
a_case 13 '{"problem": "A problem", "files": ["a.sh"], "pattern": "a"}'
benchmark
expect_failure
expect_output "Could not fetch pull request #13 from origin"
expect_no_call "claude"
expect_no_output "| Pull request |"

scenario "the pull request does not hold the case's commit: stops before any review"
repo
jq '.commit = "0123456789012345678901234567890123456789"' .tinyfactory/benchmark/7.json > "$T/case" && cp "$T/case" .tinyfactory/benchmark/7.json
benchmark
expect_failure
expect_output "Pull request #7 does not hold the commit 0123456789012345678901234567890123456789 that .tinyfactory/benchmark/7.json names."
expect_no_call "claude"

scenario "from a checkout of a branch's last commit alone, as benchmark.yml run from it makes: fetches main and the history the diff's base needs"
repo
echo later > later.txt && git add later.txt && git commit -q -m "later on main" && git push -q origin main HEAD:refs/heads/try
git clone -q --depth 1 --branch try "file://$T/origin" "$T/shallow"
cp -R .tinyfactory/benchmark "$T/shallow/.tinyfactory/"
cd "$T/shallow" || exit 1
benchmark
expect_status 0
expect_call "The diff, as \`git diff $base HEAD\` prints it"

scenario "the commit shares no history with main: stops before any review"
repo
git checkout -q --orphan apart
git commit -q --allow-empty -m "apart"
commit=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/pull/12/head"
git checkout -q main
a_case 12 '{"problem": "A problem", "files": ["a.sh"], "pattern": "a"}'
benchmark
expect_failure
expect_output "shares no history with origin/main here"
expect_no_call "claude"

scenario "a case that is not one: no pattern, a pattern jq cannot match, no problem, a short commit, no ticket"
repo
good=$(cat .tinyfactory/benchmark/7.json)
for broken in 'del(.problems[0].pattern)' '.problems[0].pattern = "(time"' '.problems = []' '.problems[0].files = []' \
  '.commit = "abc123"' 'del(.ticket.body)' '.patch = "a patch"' '.known = []' '.accepted = []'; do
  jq "$broken" <<<"$good" > .tinyfactory/benchmark/7.json
  benchmark
  expect_failure
  expect_output ".tinyfactory/benchmark/7.json is not a past case"
  expect_no_call "claude"
done
echo "not json" > .tinyfactory/benchmark/7.json
benchmark
expect_failure
expect_output ".tinyfactory/benchmark/7.json is not a past case"

scenario "a case not named after its pull request: stops before any review"
repo
mv .tinyfactory/benchmark/7.json .tinyfactory/benchmark/health.json
benchmark
expect_failure
expect_output ".tinyfactory/benchmark/health.json is not named after its pull request"
expect_no_call "claude"

scenario "no case, as in a new project: says so"
repo
rm .tinyfactory/benchmark/7.json
benchmark
expect_failure
expect_output ".tinyfactory/benchmark/ holds no case, so there is nothing to review."
expect_no_call "claude"

scenario "ci.yml lacks a reviewer's format, prompt, turn limit or tools: stops before any review"
repo
cp .tinyfactory/workflows/ci.yml "$T/ci"
for lacking in '"bug"' 'You are Ryan' 'max-turns' '--tools "Read' 'allowedTools "Read,Glob'; do
  grep -v -- "$lacking" "$T/ci" > .tinyfactory/workflows/ci.yml
  benchmark
  expect_failure
  expect_output "The review job in .tinyfactory/workflows/ci.yml does not hold "
  expect_no_call "claude"
done

scenario "no model, no effort, a variant or reviewer it does not know, or a number of cases that is not one: prints the usage"
repo
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions
expect_failure
expect_output "Usage: benchmark.sh <model> <effort> <two-sessions|one-session|no-tools> <both|adam|ryan> <past|seeded> <number of cases|all>"
for wrong in 'claude-fable-5-2 ""' '"" medium' 'claude-fable-5-2 medium three-sessions' \
  'claude-fable-5-2 medium two-sessions both 0' 'claude-fable-5-2 medium two-sessions both ten' 'claude-fable-5-2 medium two-sessions both 07' \
  'claude-fable-5-2 medium two-sessions everyone'; do
  eval "benchmark $wrong"
  expect_failure
  expect_output "Usage: benchmark.sh <model> <effort>"
done
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both future all
expect_failure
expect_output "Usage: benchmark.sh <model> <effort>"
expect_no_call "claude"

# seeded_case <pull request> <patch, or ""> [problem]...: its seeded case, at $commit.
seeded_case() {
  local pr="$1" patch="$2"
  shift 2
  mkdir -p .tinyfactory/benchmark/seeded
  printf '%s\n' "$@" | jq -s --arg commit "$commit" --arg patch "$patch" \
    '{commit: $commit, ticket: {title: "Connect the database", body: "The health check reports the database."}}
     + (if $patch == "" then {} else {patch: $patch} end) + {problems: .}' > ".tinyfactory/benchmark/seeded/$pr.json"
}
# A patch that plants two problems in what pull request 7 changes.
planted='diff --git a/change.txt b/change.txt
--- a/change.txt
+++ b/change.txt
@@ -1 +1,3 @@
 7
+sleep 600
+helper() { run "$@"; }
'

scenario "seeded: a planted problem found counts as found, one missed as missed, and a finding that matches neither as noise"
repo
seeded_case 7 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}' \
  '{"problem": "helper only forwards to run", "files": ["change.txt"], "lines": [3, 3], "pattern": "forward|wrapper"}'
answer ryan 0.50 80000 "$(at 2 "$(finding change.txt "It sleeps 600 seconds, so the check times out.")")" \
  "$(at 2 "$(finding change.txt "The file has no trailing comment.")")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all "$T/line"
expect_status 0
expect_output "| Pull request | Planted or known problem | Adam | Ryan |"
expect_output "| #7 | The check sleeps for ten minutes | missed | found |"
expect_output "| #7 | helper only forwards to run | missed | missed |"
expect_output "claude-fable-5-2, effort medium, two-sessions, 1 seeded case: 1 of 2 planted or known problems found by either reviewer"
expect_output "| Reviewer | Found | Missed | Noise |"
expect_output "| Adam | 0 | 2 | 0 |"
expect_output "| Ryan | 1 | 1 | 1 |"
expect_no_output "The query has no time limit"
[ "$(jq -c '[.set, .reviewers[1], (.unmatched_findings | map(.problem))]' "$T/line")" = '["seeded",{"reviewer":"Ryan","found":1,"missed":1,"unmatched":1,"cut_short":0},["The file has no trailing comment."]]' ] \
  || fail "expected the seeded set, Ryan's totals and the noise, found: $(cat "$T/line")"
expect_nothing_left

# edit_case <case> <jq>: changes the case's file with that jq.
edit_case() { jq "$2" ".tinyfactory/benchmark/seeded/$1.json" > "$T/case" && mv "$T/case" ".tinyfactory/benchmark/seeded/$1.json"; }

scenario "seeded: a finding that matches a known problem counts as found, one that matches an accepted finding as neither, and any other, or one far from their lines, as noise"
repo
seeded_case 7 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}'
edit_case 7 '.known = [{"problem": "The second check was never built", "files": ["other.txt", "change.txt"], "lines": [40, 41], "pattern": "never built"}]
  | .accepted = [{"finding": "A name says nothing", "files": ["change.txt"], "pattern": "name"}]'
answer adam 1.00 60000 "$(at 46 "$(finding change.txt "The second check was never built.")")" \
  "$(at 2 "$(finding change.txt "The variable's name says nothing.")")"
answer ryan 0.50 80000 "$(at 2 "$(finding change.txt "It sleeps 600 seconds.")")" \
  "$(finding other.txt "The variable's name says nothing.")" \
  "$(at 47 "$(finding change.txt "The second check was never built.")")" \
  "$(at 2 "$(finding change.txt "The file has no trailing comment.")")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all "$T/line"
expect_status 0
expect_output "| #7 | The check sleeps for ten minutes | missed | found |"
expect_output "| #7 | The second check was never built | found | missed |"
expect_output "1 seeded case: 2 of 2 planted or known problems found by either reviewer"
expect_output "| Adam | 1 | 1 | 0 |"
expect_output "| Ryan | 1 | 1 | 3 |"
[ "$(jq -c '.unmatched_findings | map([.reviewer, .file, .problem])' "$T/line")" = '[["Ryan","other.txt","The variable'"'"'s name says nothing."],["Ryan","change.txt","The second check was never built."],["Ryan","change.txt","The file has no trailing comment."]]' ] \
  || fail "expected only Ryan's three findings that match nothing as noise, found: $(cat "$T/line")"

scenario "seeded, no-tools and a diff that does not fit in the prompt: each planted and known problem of the case is left out"
repo
git checkout -q --detach main
head -c 100000 /dev/zero | tr '\0' a > big.txt
echo 7 > small.txt
git add big.txt small.txt && git commit -q -m "pull request 7"
commit=$(git rev-parse HEAD)
git checkout -q main
seeded_case 7 'diff --git a/small.txt b/small.txt
--- a/small.txt
+++ b/small.txt
@@ -1 +1,2 @@
 7
+sleep 600
' '{"problem": "The check sleeps for ten minutes", "files": ["small.txt"], "lines": [2, 2], "pattern": "sleep"}'
edit_case 7 '.known = [{"problem": "The second check was never built", "files": ["big.txt"], "pattern": "never built"}]'
run "$scripts/benchmark.sh" claude-fable-5-2 medium no-tools both seeded all
expect_status 0
expect_output "| #7 | The check sleeps for ten minutes | left out | left out |"
expect_output "| #7 | The second check was never built | left out | left out |"
expect_output "no-tools, 0 seeded cases and 1 left out, whose diff does not fit in the prompt: 0 of 0 planted or known problems found by either reviewer"
expect_no_call "claude -p"

scenario "seeded: a known problem or an accepted finding with no text, no files, no pattern or lines that are not two is no seeded case"
repo
for broken in '.known = {}' '.known = [{"files": ["change.txt"], "pattern": "x"}]' '.known = [{"problem": "x", "files": [], "pattern": "x"}]' \
  '.known = [{"problem": "x", "files": ["change.txt"], "pattern": "(x"}]' '.accepted = [{"problem": "x", "files": ["change.txt"], "pattern": "x"}]' \
  '.accepted = [{"finding": "x", "files": ["change.txt"]}]' '.known = [{"problem": "x", "files": ["change.txt"], "pattern": "x", "lines": [3, 2]}]' \
  '.accepted = [{"finding": "x", "files": ["change.txt"], "pattern": "x", "lines": [2]}]'; do
  seeded_case 7 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}'
  edit_case 7 "$broken"
  run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
  expect_failure
  expect_output ".tinyfactory/benchmark/seeded/7.json is not a seeded case"
done
expect_no_call "claude -p"

scenario "seeded: a finding within 5 lines of the planted ones counts as found, and one further away or with no line as noise"
repo
seeded_case 7 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [20, 22], "pattern": "sleep"}'
answer adam 1.00 60000 "$(at 15 "$(finding change.txt "It sleeps 600 seconds.")")"
answer ryan 0.50 80000 "$(at 27 "$(finding change.txt "It sleeps 600 seconds.")")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_status 0
expect_output "| #7 | The check sleeps for ten minutes | found | found |"
answer adam 1.00 60000 "$(at 14 "$(finding change.txt "It sleeps 600 seconds.")")"
answer ryan 0.50 80000 "$(at 28 "$(finding change.txt "It sleeps 600 seconds.")")" \
  "$(finding change.txt "It sleeps 600 seconds." | jq -c 'del(.line)')"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_status 0
expect_output "| #7 | The check sleeps for ten minutes | missed | missed |"
expect_output "| Adam | 0 | 1 | 1 |"
expect_output "| Ryan | 0 | 1 | 2 |"

scenario "seeded: the reviewers are given the commit with its problems planted, in the diff and in the checkout, and nothing that tells them apart"
repo
seeded_case 7 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}'
stub claude '
  if [ "$1" = --version ]; then cat "$T/version"; exit; fi
  cat change.txt >> "$T/checkout"
  git log --all --format=%s >> "$T/reachable"
  git diff FETCH_HEAD HEAD >> "$T/fetched"
  git log -g --format=%H | grep -vxF "$(git rev-parse HEAD)" >> "$T/reflog"
  git log -1 --format="%an %ae %aI %cn %ce %cI" >> "$T/people"
  printf "%s\n" "$*" >> "$T/prompts"
  case "$*" in *"You are Adam."*) cat "$T/adam" ;; *) cat "$T/ryan" ;; esac'
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_status 0
grep -qxF '+sleep 600' "$T/prompts" || fail "expected the planted line in the diff given, found: $(cat "$T/prompts")"
[ "$(sort -u "$T/checkout" | paste -s -d , -)" = '7,helper() { run "$@"; },sleep 600' ] \
  || fail "expected the planted lines in the checkout, found: $(cat "$T/checkout")"
[ "$(sort -u "$T/reachable" | paste -s -d , -)" = "main,pull request 7" ] \
  || fail "expected only the commit's own history, found: $(sort -u "$T/reachable")"
[ ! -s "$T/fetched" ] || fail "expected FETCH_HEAD to be the planted commit, found the diff: $(cat "$T/fetched")"
[ ! -s "$T/reflog" ] || fail "expected the reflog to name only the planted commit, found: $(cat "$T/reflog")"
[ "$(sort -u "$T/people")" = "$(git log -1 --format="%an %ae %aI %cn %ce %cI" "$commit")" ] \
  || fail "expected the commit's own author and committer, found: $(sort -u "$T/people")"

scenario "seeded: a case with no problem planted counts each finding as noise, a past case is not reviewed, and the first by number come first"
repo
seeded_case 7 ""
pull_request 12
seeded_case 12 ""
answer adam 1.00 60000 "$(finding change.txt "The value is not checked.")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded 1
expect_status 0
expect_output "1 seeded case: 0 of 0 planted or known problems found by either reviewer"
expect_output "| Adam | 0 | 0 | 1 |"
expect_output "| Ryan | 0 | 0 | 0 |"
expect_no_output "| #7 |"
grep -q "review pull request #7 " "$T/calls" || fail "expected #7 reviewed"
! grep -q "review pull request #12 " "$T/calls" || fail "expected #12 left for a run of two cases"

scenario "seeded: a patch that does not apply to its commit stops the run before any review, leaving nothing behind"
repo
seeded_case 7 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}'
pull_request 12
seeded_case 12 "$planted" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}'
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_failure
expect_output "The patch of .tinyfactory/benchmark/seeded/12.json does not apply to its commit $commit"
expect_no_call "claude -p"
expect_nothing_left
[ -z "$(git status --porcelain -- change.txt)" ] || fail "expected the repo's own files untouched"

scenario "seeded: problems with no patch, a patch with no problem, or a problem with no planted lines or with two files is no seeded case; and no seeded case is nothing to review"
repo
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_failure
expect_output ".tinyfactory/benchmark/seeded/ holds no case"
seeded_case 7 "" '{"problem": "The check sleeps for ten minutes", "files": ["change.txt"], "lines": [2, 2], "pattern": "sleep"}'
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_failure
expect_output ".tinyfactory/benchmark/seeded/7.json is not a seeded case"
seeded_case 7 "$planted"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
expect_failure
expect_output ".tinyfactory/benchmark/seeded/7.json is not a seeded case"
for problem in '{"problem": "The check sleeps", "files": ["change.txt"], "pattern": "sleep"}' \
  '{"problem": "The check sleeps", "files": ["change.txt"], "lines": [3, 2], "pattern": "sleep"}' \
  '{"problem": "The check sleeps", "files": ["change.txt"], "lines": [0, 2], "pattern": "sleep"}' \
  '{"problem": "The check sleeps", "files": ["change.txt"], "lines": [2], "pattern": "sleep"}' \
  '{"problem": "The check sleeps", "files": ["change.txt"], "lines": [2, 2, 3], "pattern": "sleep"}' \
  '{"problem": "The check sleeps", "files": ["change.txt", "other.txt"], "lines": [2, 2], "pattern": "sleep"}'; do
  seeded_case 7 "$planted" "$problem"
  run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both seeded all
  expect_failure
  expect_output ".tinyfactory/benchmark/seeded/7.json is not a seeded case"
  expect_output "each of its problems names one file and the first and last lines the patch plants it on"
done
expect_no_call "claude -p"

scenario "the run's line: the date, the run, the commit, Claude Code's version, what was asked, and each reviewer's and session's totals"
repo
pull_request 9
a_case 9 '{"problem": "The route has no test", "files": ["src/route.ts"], "pattern": "test"}'
answer ryan 0.504 80000 "$(finding src/health.ts "The query has no time limit, so the check never ends.")"
export GITHUB_RUN_ID=46643595226
run "$scripts/benchmark.sh" claude-opus-5-5 high two-sessions both past all "$T/line"
unset GITHUB_RUN_ID
expect_status 0
expect_output "| Ryan | 1 | 1 |"
expected=$(jq -nc --arg date "$(date -u +%F)" --arg commit "$(git rev-parse HEAD)" '{date: $date, run: 46643595226,
  commit: $commit, claude_code: "2.1.330", model: "claude-opus-5-5", effort: "high", variant: "two-sessions", set: "past", cases: 2,
  left_out: 0, reviewers: [{reviewer: "Adam", found: 0, missed: 2, unmatched: 0, cut_short: 0}, {reviewer: "Ryan", found: 1, missed: 1, unmatched: 1, cut_short: 0}],
  sessions: [{session: "Adam", cost: 2, turns: 18}, {session: "Ryan", cost: 1.01, turns: 18}],
  unmatched_findings: [{pr: 9, file: "src/health.ts", line: 9, kind: "bug", problem: "The query has no time limit, so the check never ends.",
    fix: "Change it.", reviewer: "Ryan"}]}')
[ "$(cat "$T/line")" = "$expected" ] || fail "expected the line $expected, found: $(cat "$T/line")"
expect_nothing_left

scenario "the run's line of one session for both reviewers: the session's totals, and run null outside a workflow run"
repo
unset GITHUB_RUN_ID
run "$scripts/benchmark.sh" claude-fable-5-2 medium one-session both past all "$T/line"
expect_status 0
[ "$(jq -c '[.run, .variant, .cases, .sessions]' "$T/line")" = '[null,"one-session",1,[{"session":"Adam and Ryan","cost":2,"turns":12}]]' ] \
  || fail "expected one session's totals and no run, found: $(cat "$T/line")"

scenario "the run's line of no-tools: counts the case left out apart from those reviewed, and no session when none ran"
repo
git checkout -q --detach main
head -c 100000 /dev/zero | tr '\0' a > big.txt
git add big.txt && git commit -q -m "pull request 12"
commit=$(git rev-parse HEAD)
git push -q origin "HEAD:refs/pull/12/head"
git checkout -q main
a_case 12 '{"problem": "A big problem", "files": ["big.txt"], "pattern": "a"}'
run "$scripts/benchmark.sh" claude-fable-5-2 medium no-tools both past all "$T/line"
expect_status 0
[ "$(jq -c '[.cases, .left_out]' "$T/line")" = '[1,1]' ] || fail "expected one case reviewed and one left out, found: $(cat "$T/line")"
rm .tinyfactory/benchmark/7.json
run "$scripts/benchmark.sh" claude-fable-5-2 medium no-tools both past all "$T/line"
expect_status 0
[ "$(jq -c '[.cases, .left_out, .reviewers, .sessions]' "$T/line")" = '[0,1,[{"reviewer":"Adam","found":0,"missed":0,"unmatched":0,"cut_short":0},{"reviewer":"Ryan","found":0,"missed":0,"unmatched":0,"cut_short":0}],[]]' ] \
  || fail "expected no case reviewed and no session, found: $(cat "$T/line")"

scenario "the run's line of one reviewer: that reviewer's found and missed, and its session alone"
repo
answer ryan 0.50 80000 "$(finding src/health.ts "The query has no time limit.")"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions ryan past all "$T/line"
expect_status 0
[ "$(jq -c '[.reviewers, .sessions]' "$T/line")" = '[[{"reviewer":"Ryan","found":1,"missed":0,"unmatched":0,"cut_short":0}],[{"session":"Ryan","cost":0.5,"turns":9}]]' ] \
  || fail "expected Ryan's totals alone, found: $(cat "$T/line")"

scenario "claude --version prints no version: stops before any review, as the line could not say what ran it"
repo
rm "$T/version"
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both past all "$T/line"
expect_failure
expect_output "claude --version printed no version"
expect_no_call "claude -p"
[ ! -e "$T/line" ] || fail "expected no line"

scenario "the line cannot be written: fails after printing the tables, saying it will not be recorded"
repo
run "$scripts/benchmark.sh" claude-fable-5-2 medium two-sessions both past all "$T/missing/line"
expect_failure
expect_output "| Adam | 0 | 1 |"
expect_output "The run's line could not be written to $T/missing/line, so it will not be recorded"
expect_nothing_left

# a_run <id> [unmatched finding]...: a run's line as benchmark.sh writes it.
a_run() {
  local run="$1"
  shift
  printf '%s\n' "$@" | jq -sc --argjson run "$run" '{date: "2026-12-01", run: $run, commit: "8090f092e48f6af6d7d8a08736bb1e5cdc326d09",
    claude_code: "2.1.330", model: "claude-opus-5-5", effort: "high", variant: "two-sessions", cases: 10, left_out: 0,
    reviewers: [{reviewer: "Adam", found: 7, missed: 6, unmatched: length}], sessions: [{session: "Adam", cost: 6.51, turns: 105}],
    unmatched_findings: .}'
}
# recorded <id>: the line of a_run <id> as benchmark.jsonl holds it.
recorded() { a_run "$1" | jq -c 'del(.unmatched_findings)'; }
benchmarks() { on_github show sessions:benchmark.jsonl 2>/dev/null; }
record() { run "$scripts/benchmark.sh" record; }

scenario "record: adds the run's line after those already on the sessions branch"
sessions_remote sessions
record <<<"$(a_run 1)"
record <<<"$(a_run 2)"
expect_status 0
expect_output "recorded benchmark run 2 in benchmark.jsonl, and its unmatched findings in benchmark/2.jsonl, on the sessions branch"
[ "$(benchmarks)" = "$(recorded 1)"$'\n'"$(recorded 2)" ] || fail "expected the two lines in order, found: $(benchmarks)"
[ "$(on_github log -1 --format=%s sessions)" = "benchmark: run 2" ] || fail "expected the commit to name the run"
pushed_files | grep -qx pr-7/adam.json || fail "expected the transcript already there to stay"

scenario "record: saves the run's unmatched findings beside benchmark.jsonl, one a line, and leaves them out of its line"
sessions_remote sessions
first=$(jq -nc '{pr: 7, file: "a.sh", line: 3, kind: "bug", problem: "It fails on a space.", fix: "Quote it.", reviewer: "Ryan"}')
second=$(jq -nc '{pr: 12, file: "b.sh", kind: "design", problem: "A wrapper that only forwards.", fix: "Inline it.", reviewer: "Adam"}')
line=$(a_run 46643595226 "$first" "$second")
record <<<"$line"
expect_status 0
[ "$(on_github show sessions:benchmark/46643595226.jsonl)" = "$first"$'\n'"$second" ] \
  || fail "expected the two findings, found: $(on_github show sessions:benchmark/46643595226.jsonl)"
[ "$(benchmarks)" = "$(jq -c 'del(.unmatched_findings)' <<<"$line")" ] || fail "expected the line without its findings, found: $(benchmarks)"
record <<<"$(a_run 46643595226 "$first")"
expect_status 0
[ "$(on_github show sessions:benchmark/46643595226.jsonl)" = "$first"$'\n'"$second"$'\n'"$first" ] \
  || fail "expected a second attempt of the run to add its finding after the first's, found: $(on_github show sessions:benchmark/46643595226.jsonl)"
record <<<"$(a_run 2)"
expect_status 0
[ -z "$(on_github show sessions:benchmark/2.jsonl)" ] || fail "expected an empty file for a run with no unmatched finding"

scenario "record: makes the sessions branch when there is none"
sessions_remote
record <<<"$(a_run 1)"
expect_status 0
[ "$(benchmarks)" = "$(recorded 1)" ] || fail "expected the line on a new sessions branch, found: $(pushed_files)"

scenario "record: every push is rejected: fails, saying the result is only in the run's summary"
sessions_remote sessions
rejects_pushes
record <<<"$(a_run 1)"
expect_failure
expect_output "Benchmark run 1 could not be written to benchmark.jsonl on the sessions branch: its result is only in the run's summary."
[ "$(pushes)" = 6 ] || fail "expected six tries, found $(pushes)"
expect_nothing_left

scenario "record: a line with no run, or no line: records nothing"
sessions_remote sessions
for line in "$(a_run null)" "$(a_run 1 | jq -c 'del(.unmatched_findings)')" "" "not json"; do
  record <<<"$line"
  expect_failure
  expect_output "The line on stdin is not a benchmark run's"
done
[ -z "$(benchmarks)" ] || fail "expected nothing recorded"

scenario "record: GH_TOKEN or GITHUB_REPOSITORY is not set: records nothing"
sessions_remote sessions
unset GH_TOKEN
record <<<"$(a_run 1)"
expect_failure
expect_output "GH_TOKEN and GITHUB_REPOSITORY are not both set, so benchmark run 1 is not recorded."
[ -z "$(benchmarks)" ] || fail "expected nothing recorded"
