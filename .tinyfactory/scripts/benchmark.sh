#!/usr/bin/env bash
# Has Adam and Ryan review cases again, with one model and one variant of the review, and prints what each found.
# Usage: benchmark.sh <model> <effort> <variant> <reviewer> <set> <cases> [line-file]   (from the repo root of a clone, with the `claude` CLI signed in)
#        <variant> is one-session, the one session review.sh runs for both reviewers, which holds both skills and gives
#        both verdicts; two-sessions, a session for each, as review.sh ran them before decisions A908, Adam's with no tools
#        when the diff fits; or no-tools, the two sessions with no tools, answering from the prompt alone.
#        <reviewer> is both, adam or ryan: a run for one reviewer starts only its sessions and prints only its columns.
#        one-session takes both.
#        <set> is past, the cases of .tinyfactory/benchmark/, or seeded, those of .tinyfactory/benchmark/seeded/.
#        <cases> is how many cases to review, the first by pull request number, so that two runs review the same ones;
#        or all. A case whose diff does not fit in the prompt is left out of no-tools, as its session could not read it.
#        A case is <pull request>.json: {commit, ticket: {title, body}, problems: [{problem, files, pattern}]}. A past
#        case's problems are those its reviews raised, so a finding that matches none may still be a real problem. A
#        seeded case also holds a patch, which plants its problems in the commit; one with no problems holds none. Each
#        of its problems names one file and holds lines: [first, last], the lines of that file the patch plants it on.
#        A seeded case may also hold known: [{problem, files, pattern, lines}], true problems its commit already had,
#        which count as found or missed as a planted one does, and accepted: [{finding, files, pattern, lines}], true
#        findings too small to count, which a finding may match to count as neither found nor noise. Their lines are
#        left out only for what is on no line. A finding that matches no planted or known problem and no accepted
#        finding is noise.
#        A finding matches a problem or an accepted finding when it names one of its files and its words match the
#        pattern, and, when it holds lines, the finding's line is within 5 lines of them.
#        A review whose session answers with no list of findings, as one that reaches its turn limit does, is cut short:
#        it counts as neither found nor missed, and its session's cost and turns stay in the totals. The run fails when
#        every review was cut short, or when a session prints no result, which holds no cost to count.
#        Prints a Markdown table, a row for each known or planted problem saying whether each reviewer found it, missed
#        it or was cut short, then one with what each reviewer found, missed and raised that matches no problem or
#        accepted finding and how many of its reviews were cut short, and one with what each session cost, how long it
#        took and how many turns.
#        With a line-file, also writes the run's line there as JSON: the date, the workflow run's id ($GITHUB_RUN_ID,
#        or null), the commit, the Claude Code version, the model, effort, variant, set, cases reviewed and left out, each
#        reviewer's found, missed, unmatched and cut_short, each session's cost in all and turns in all, and in unmatched_findings
#        the findings that match no problem or accepted finding, each with its pull request and reviewer.
#        benchmark.sh record < line-file   adds that line, less unmatched_findings, to benchmark.jsonl on the `sessions`
#                                          branch, and those findings to benchmark/<run>.jsonl there, one a line. Run
#                                          again, it adds them again: two attempts of a run share its id.
#                                          Needs GH_TOKEN (contents: write) and GITHUB_REPOSITORY.
set -euo pipefail

usage="Usage: benchmark.sh <model> <effort> <two-sessions|one-session|no-tools> <both|adam|ryan> <past|seeded> <number of cases|all> [line-file] | record"
die() { echo "$1" >&2; exit 1; }

if [ $# -eq 1 ] && [ "$1" = record ]; then
  line=$(jq -ce 'select((.run | type) == "number" and (.model | type) == "string" and (.reviewers | type) == "array"
    and (.unmatched_findings | type) == "array")' 2>/dev/null) \
    || die "The line on stdin is not a benchmark run's, with its run's id, so nothing is recorded."
  run=$(jq -r .run <<<"$line")
  [ -n "${GH_TOKEN:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ] \
    || die "GH_TOKEN and GITHUB_REPOSITORY are not both set, so benchmark run $run is not recorded."
  . "$(dirname "$0")/sessions-branch.sh"
  # add_line <clone>: what push_to_sessions runs in each fresh clone of the branch.
  add_line() {
    jq -c 'del(.unmatched_findings)' <<<"$line" >> "$1/benchmark.jsonl" \
      && mkdir -p "$1/benchmark" && jq -c '.unmatched_findings[]' <<<"$line" >> "$1/benchmark/$run.jsonl"
  }
  push_to_sessions "benchmark: run $run" add_line \
    || die "Benchmark run $run could not be written to benchmark.jsonl on the sessions branch: its result is only in the run's summary."
  echo "recorded benchmark run $run in benchmark.jsonl, and its unmatched findings in benchmark/$run.jsonl, on the sessions branch"
  exit 0
fi

[ $# -eq 6 ] || [ $# -eq 7 ] || die "$usage"
[ -n "$1" ] && [ -n "$2" ] || die "$usage"
model="$1"
effort="$2"
variant="$3"
set="$5"
cases="$6"
line_file="${7:-}"
case "$set" in
  past) folder=.tinyfactory/benchmark kind=known noise="Matching no known problem" ;;
  seeded) folder=.tinyfactory/benchmark/seeded kind="planted or known" noise=Noise ;;
  *) die "$usage" ;;
esac
case "$variant" in two-sessions|one-session|no-tools) ;; *) die "$usage" ;; esac
chosen="$4"
case "$chosen" in both) reviewers='["Adam","Ryan"]' ;; adam) reviewers='["Adam"]' ;; ryan) reviewers='["Ryan"]' ;; *) die "$usage" ;; esac
[ "$variant" != one-session ] || [ "$chosen" = both ] \
  || die "one-session is one session for both reviewers, so it cannot review with $chosen alone: use two-sessions or no-tools."
[[ "$cases" =~ ^[1-9][0-9]*$ ]] || [ "$cases" = all ] || die "$usage"
if [ -n "$line_file" ]; then
  # Read before the first review, so that no review is paid for in a run whose line could not say what ran it.
  claude_code=$(claude --version) && claude_code="${claude_code%% *}" && [ -n "$claude_code" ] \
    || die "claude --version printed no version, so the run's line could not say which Claude Code ran it."
  head=$(git rev-parse HEAD) || die "The commit checked out here is not known, so the run's line could not name it."
fi

set -- "$folder"/*.json
[ -f "$1" ] || die "$folder/ holds no case, so there is nothing to review. Run benchmark.sh from the repo root."
# In the order of their pull requests, which the shell's order of names is not: 12 before 7.
# shellcheck disable=SC2046
set -- $(printf '%s\n' "$@" | awk -F / '{ print $NF, $0 }' | sort -n | cut -d ' ' -f 2)
[ "$cases" = all ] || set -- "${@:1:$cases}"

# reviewer <name>: sets $schema, $opening, $turns, $both_turns, $available and $tools to that reviewer's format and the
# first line of its prompt, and the turn limits of one review and of one session for both, the tools it holds and the
# tools less `gh` it may use of the `review` job in ci.yml, read from there so the two cannot differ.
reviewer() {
  local job limit
  job=$(awk '/^  [A-Za-z0-9_-]+:/ { at = $1; sub(/:.*/, "", at) } at == "review"' .tinyfactory/workflows/ci.yml)
  schema=$(sed -n "s/^ *$1_SCHEMA: '\(.*\)'[^']*$/\1/p" <<<"$job" | head -n 1 | jq -ce 'select(type == "object")') \
    && opening=$(awk -v key="$1_PROMPT:" '$1 == key && $2 == "|" { getline; sub(/^ */, ""); print; exit }' <<<"$job") \
    && [[ "$opening" == *"$number"* ]] \
    && limit=$(grep -oE -- '--max-turns ([0-9]+|\$\{\{[^}]* [0-9]+ \}\})' <<<"$job" | head -n 1) \
    && both_turns=$(grep -oE '[0-9]+' <<<"$limit" | head -n 1) && turns=$(grep -oE '[0-9]+' <<<"$limit" | tail -n 1) \
    && available=$(grep -o -- '--tools "[^"]*"' <<<"$job" | head -n 1 | cut -d '"' -f 2) && [ -n "$available" ] \
    && tools=$(grep -o -- '--allowedTools "[^"]*"' <<<"$job" | head -n 1 | cut -d '"' -f 2 | tr , '\n' | grep -v '^Bash(gh[ :]' | paste -s -d , -) \
    || die "The review job in .tinyfactory/workflows/ci.yml does not hold $1_SCHEMA, $1_PROMPT for pull request #$number, --max-turns, --tools and --allowedTools, so what a review is given is not known."
}
# shellcheck disable=SC2016
number='${{ github.event.pull_request.number }}'
reviewer ADAM
adam_schema="$schema" adam_opening="$opening"
reviewer RYAN
ryan_schema="$schema" ryan_opening="$opening"
adam_skill=.claude/skills/review-architecture/SKILL.md
ryan_skill=.claude/skills/review-code/SKILL.md
if [ "$variant" = no-tools ]; then
  tools_given=(--tools "")
else
  tools_given=(--tools "$available" --allowedTools "$tools" --disallowedTools "Bash(gh:*)")
fi

work=$(mktemp -d) || die "Could not make a folder for the checkouts with mktemp."
trap 'rm -rf "$work"' EXIT

# plant <case> <commit>: prints a new commit that is <commit> with the case's patch applied, under the same parents,
# author, committer and message. The reviewer's checkout then holds no commit, ref or reflog entry without the planted
# lines, so neither `git diff` nor `git log` can tell them apart from the pull request's work.
plant() {
  local tree parents
  rm -f "$work/index"
  GIT_INDEX_FILE="$work/index" git read-tree "$2" \
    && jq -j .patch "$1" | GIT_INDEX_FILE="$work/index" git apply --cached \
    && tree=$(GIT_INDEX_FILE="$work/index" git write-tree) \
    && parents=$(git rev-parse "$2^@" | sed 's/^/-p /') || return 1
  # shellcheck disable=SC2046,SC2086
  git log -1 --format=%B "$2" | GIT_AUTHOR_NAME=$(git log -1 --format=%an "$2") GIT_AUTHOR_EMAIL=$(git log -1 --format=%ae "$2") \
    GIT_AUTHOR_DATE=$(git log -1 --format=%aI "$2") GIT_COMMITTER_NAME=$(git log -1 --format=%cn "$2") \
    GIT_COMMITTER_EMAIL=$(git log -1 --format=%ce "$2") GIT_COMMITTER_DATE=$(git log -1 --format=%cI "$2") \
    git commit-tree "$tree" $parents
}

# Every case is read and fetched before the first review, so no review is paid for in a run that cannot finish.
# Each line of $bases is "<pull request> <base> <commit to review>".
bases=""
for case in "$@"; do
  pr=$(basename "$case" .json)
  [[ "$pr" =~ ^[0-9]+$ ]] || die "$case is not named after its pull request, as 285.json is."
  jq -e --arg set "$set" '
    def lines: .lines | type == "array" and length == 2 and all(.[]; type == "number" and . >= 1 and floor == .) and .[0] <= .[1];
    def matchable($key): (.[$key] | type == "string") and (.files | type == "array" and length > 0)
      and (.pattern as $pattern | "" | test($pattern; "i") | type == "boolean") and (.lines == null or lines);
    (.commit | type == "string" and test("^[0-9a-f]{40}$"))
    and (.ticket | (.title | type == "string") and (.body | type == "string"))
    and (.problems | type == "array")
    and (if $set == "seeded" then (.patch | type == "string") == (.problems | length > 0)
      else .patch == null and (.problems | length > 0) and .known == null and .accepted == null end)
    and all(.problems[]; matchable("problem") and ($set != "seeded" or ((.files | length == 1) and lines)))
    and (.known // [] | type == "array" and all(.[]; matchable("problem")))
    and (.accepted // [] | type == "array" and all(.[]; matchable("finding")))' "$case" >/dev/null 2>&1 \
    || die "$case is not a $set case: it holds a commit of 40 characters, a ticket's title and body, and problems, each with its files and a pattern jq can match. A past case holds a problem or more and no patch, known or accepted; a seeded case holds a patch when it holds problems, and none when it holds none, and each of its problems names one file and the first and last lines the patch plants it on. Its known problems and accepted findings each hold their text, files and a pattern, and may hold their first and last lines."
  commit=$(jq -r .commit "$case")
  # A diff is measured from where the case's commit left main, which a shallow checkout of any branch lacks.
  whole=()
  [ "$(git rev-parse --is-shallow-repository)" = false ] || whole=(--unshallow)
  git fetch --quiet ${whole[@]+"${whole[@]}"} origin "+refs/heads/main:refs/remotes/origin/main" "refs/pull/$pr/head" \
    || die "Could not fetch pull request #$pr from origin, so its case cannot be reviewed."
  git cat-file -e "$commit^{commit}" 2>/dev/null \
    || die "Pull request #$pr does not hold the commit $commit that $case names."
  base=$(git merge-base origin/main "$commit") \
    || die "The commit $commit of $case shares no history with origin/main here, so its diff is not known."
  reviewed="$commit"
  if jq -e 'has("patch")' "$case" >/dev/null; then
    reviewed=$(plant "$case" "$commit") \
      || die "The patch of $case does not apply to its commit $commit, so its planted problems cannot be reviewed."
  fi
  bases+="$pr $base $reviewed"$'\n'
done

: > "$work/problems"
: > "$work/sessions"
: > "$work/unmatched"
: > "$work/cut"
left_out=0
reviews=0

# stopped <name>: a session that printed no result holds no cost to count, so the benchmark stops.
stopped() {
  die "$1's review of pull request #$pr printed no result, so the benchmark stopped: its table holds only the cases before this one. claude printed: ${response:-nothing}"
}

# session <name> <system prompt file> <schema> <prompt> <claude arguments>...: one session of the case checked out in
# $work/tree, given the skills as that commit has them in its system prompt, as review.sh gives them. Its response is
# left in $response, and its cost, time and turns are added to $work/sessions.
session() {
  local name="$1" system="$2" schema="$3" prompt="$4"
  shift 4
  response=$(cd "$work/tree" && claude -p "$prompt" --model "$model" --effort "$effort" "$@" \
    --append-system-prompt-file "$system" \
    --setting-sources project --strict-mcp-config --mcp-config '{"mcpServers":{}}' \
    --json-schema "$schema" --output-format json) || true
  jq -e '(.total_cost_usd | type == "number")
    and (.duration_ms | type == "number") and (.num_turns | type == "number")' <<<"$response" >/dev/null 2>&1 \
    || stopped "$name"
  jq -c --arg session "$name" '{session: $session, cost: .total_cost_usd, ms: .duration_ms, turns: .num_turns}' <<<"$response" >> "$work/sessions"
}
# findings <reviewer> <path>: the reviewer's findings at that jq path of the last session's response, each with the
# reviewer's name, added to $work/findings. With no list there, the review was cut short, and $work/cut says so.
findings() {
  reviews=$((reviews + 1))
  if jq -e ".structured_output$2 | type == \"array\"" <<<"$response" >/dev/null 2>&1; then
    jq -c --arg reviewer "$1" ".structured_output$2[] | .reviewer = \$reviewer" <<<"$response" >> "$work/findings"
  else
    jq -nc --argjson pr "$pr" --arg reviewer "$1" '{pr: $pr, reviewer: $reviewer}' >> "$work/cut"
  fi
}

jq -r --arg kind "$kind" '"| Pull request | \($kind | ascii_upcase | .[:1])\($kind[1:]) problem | \(join(" | ")) |", "|---|---|\(map("---|") | join(""))"' <<<"$reviewers"
for case in "$@"; do
  pr=$(basename "$case" .json)
  base=$(awk -v pr="$pr" '$1 == pr { print $2 }' <<<"$bases")
  reviewed=$(awk -v pr="$pr" '$1 == pr { print $3 }' <<<"$bases")
  # A repository that holds the case's commit, its problems planted in a seeded case, and nothing later: main's history
  # names the known problems.
  git init --quiet --initial-branch=case "$work/tree" \
    && git -C "$work/tree" fetch --quiet "$PWD" "$reviewed" \
    && git -C "$work/tree" checkout --quiet --detach FETCH_HEAD \
    && git -C "$work/tree" diff "$base" HEAD > "$work/diff" \
    || die "Could not check out the commit of $case, so it cannot be reviewed."
  # What stands in for the pull request on GitHub: the ticket, the diff and each changed file whole, while they fit in the
  # 100000 bytes that review.sh gives the files in its prompt.
  adam_tools=("${tools_given[@]}")
  ticket="# $(jq -r .ticket.title "$case")

$(jq -r .ticket.body "$case")"
  if [ $(( $(printf '%s' "$ticket" | wc -c) + $(wc -c < "$work/diff") )) -le 100000 ]; then
    diff="The diff, as \`git diff $base HEAD\` prints it, is between the lines \`----- begin diff -----\` and \`----- end diff -----\`.

----- begin diff -----
$(cat "$work/diff")
----- end diff -----"
    # As review.sh starts Adam when everything fits in his prompt.
    [ "$variant" != two-sessions ] || adam_tools=(--tools "")
  else
    diff="The diff is too long for this prompt: run \`git diff $base HEAD\`."
    # A session with no tools could not read the diff, so its response would be counted as a review of nothing.
    if [ "$variant" = no-tools ]; then
      jq -r --arg pr "$pr" --argjson reviewers "$reviewers" \
        '(.problems + (.known // []))[] | "| #\($pr) | \(.problem) | \($reviewers | map("left out") | join(" | ")) |"' "$case"
      left_out=$((left_out + 1))
      rm -rf "$work/tree"
      continue
    fi
  fi
  left=$((100000 - $(printf '%s\n\n%s' "$ticket" "$diff" | wc -c)))
  given_files=""
  git -C "$work/tree" diff --numstat -z --no-renames --diff-filter=d "$base" HEAD > "$work/changed" \
    || die "Could not list the files the commit of $case changes, so it cannot be reviewed."
  while IFS=$'\t' read -r -d '' added _ path; do
    # As review.sh leaves out a file that is not text, or is a link.
    [ "$added" != - ] && [ -f "$work/tree/$path" ] && [ ! -L "$work/tree/$path" ] || continue
    part="The file $path, as the commit has it, is between the lines \`----- begin file -----\` and \`----- end file -----\`.

----- begin file -----
$(cat "$work/tree/$path")
----- end file -----"
    [ "$(printf '%s' "$part" | wc -c)" -lt "$left" ] || part="The file $path does not fit in this prompt: read it in the checkout."
    left=$((left - $(printf '%s\n\n' "$part" | wc -c)))
    given_files+=$'\n\n'"$part"
  done < "$work/changed"
  given="This pull request is a replay, so use no \`gh\`. The ticket's title and text follow, then the diff, then each file it changes whole.

$ticket

$diff$given_files"
  adam="${adam_opening//$number/$pr}"
  ryan="${ryan_opening//$number/$pr}"
  : > "$work/findings"
  if [ "$variant" = one-session ]; then
    ADAM_PROMPT="$adam" RYAN_PROMPT="$ryan" ADAM_SCHEMA="$adam_schema" RYAN_SCHEMA="$ryan_schema" \
      "$(dirname "$0")/join-reviews.sh" "$work/tree/$adam_skill" "$work/tree/$ryan_skill" "$work/one" 2>/dev/null \
      || die "The commit of $case holds no $adam_skill or no $ryan_skill, so one session cannot be given both."
    session "Adam and Ryan" "$work/one/skills.md" "$(cat "$work/one/schema.json")" "$(cat "$work/one/prompt.md")

$given" --max-turns "$both_turns" "${tools_given[@]}"
    findings Adam .adam.findings
    findings Ryan .ryan.findings
  else
    if [ "$chosen" != ryan ]; then
      session Adam "$adam_skill" "$adam_schema" "$adam

$given" --max-turns "$turns" "${adam_tools[@]}"
      findings Adam .findings
    fi
    if [ "$chosen" != adam ]; then
      session Ryan "$ryan_skill" "$ryan_schema" "$ryan

$given" --max-turns "$turns" "${tools_given[@]}"
      findings Ryan .findings
    fi
  fi
  rm -rf "$work/tree"
  # A finding matches a problem or an accepted finding when it is in one of its files and in the case's words, and near
  # its lines when it holds them, so that a pattern's word cannot match a finding elsewhere in the file (#887). Within 5
  # lines, as a reviewer may cite the line of the function or of the call beside the one named.
  matches='def matches($known): (.file | ltrimstr("./")) as $file
    | ($known.files | index($file)) != null
      and ($known.lines == null or (.line >= $known.lines[0] - 5 and .line <= $known.lines[1] + 5))
      and ("\(.problem) \(.fix)" | gsub("\n"; " ") | test($known.pattern; "i"));'
  jq -c --slurpfile findings "$work/findings" --slurpfile cut "$work/cut" --argjson pr "$pr" --argjson reviewers "$reviewers" "$matches"'
    (.problems + (.known // []))[] | . as $known
    | def found($reviewer): if any($cut[]; .pr == $pr and .reviewer == $reviewer) then "cut short"
        elif any($findings[]; .reviewer == $reviewer and matches($known)) then "found" else "missed" end;
      {problem} + ([$reviewers[] | {(.): found(.)}] | add)' "$case" > "$work/results"
  # Each finding that matches no problem or accepted finding: noise in a seeded case, a possible false alarm in a past
  # one. Each false alarm can cost a fix round.
  jq -c --slurpfile findings "$work/findings" --argjson pr "$pr" "$matches"'
    (.problems + (.known // []) + (.accepted // [])) as $problems | $findings[] | select(. as $finding | any($problems[]; . as $known | $finding | matches($known)) | not)
    | {pr: $pr} + .' "$case" >> "$work/unmatched"
  jq -r --arg pr "$pr" --argjson reviewers "$reviewers" '. as $row
    | "| #\($pr) | \(.problem) | \($reviewers | map($row[.]) | join(" | ")) |"' "$work/results"
  cat "$work/results" >> "$work/problems"
done

jq -rs --slurpfile problems "$work/problems" --slurpfile unmatched "$work/unmatched" --slurpfile cut "$work/cut" --arg model "$model" --arg effort "$effort" --arg variant "$variant" \
  --arg set "$set" --arg kind "$kind" --arg noise "$noise" \
  --argjson cases "$(($# - left_out))" --argjson left_out "$left_out" --argjson reviewers "$reviewers" '
  def dollars: (. * 100 | round) as $cents
    | "$\($cents / 100 | floor).\($cents % 100 | tostring | if length < 2 then "0" + . else . end)";
  def mean(f): map(f) | add / length;
  ($problems | map(select(. as $row | any($reviewers[]; $row[.] != "cut short"))) | length) as $known
  | "",
    "\($model), effort \($effort), \($variant), \($cases) \($set) case\(if $cases == 1 then "" else "s" end)\(if $left_out > 0 then " and \($left_out) left out, whose diff does not fit in the prompt" else "" end): \($problems | map(select(. as $row | any($reviewers[]; $row[.] == "found"))) | length) of \($known) \($kind) problems found by \(if ($reviewers | length) > 1 then "either reviewer" else $reviewers[0] end), \(map(.cost) | add // 0 | dollars) in all.",
    "",
    "| Reviewer | Found | Missed | \($noise) | Cut short |",
    "|---|---|---|---|---|",
    ($reviewers[] as $reviewer
      | "| \($reviewer) | \($problems | map(select(.[$reviewer] == "found")) | length) | \($problems | map(select(.[$reviewer] == "missed")) | length) | \($unmatched | map(select(.reviewer == $reviewer)) | length) | \($cut | map(select(.reviewer == $reviewer)) | length) |"),
    "",
    "| Session | Cost a session | Time a session | Turns a session | Cost in all |",
    "|---|---|---|---|---|",
    (group_by(.session)[]
      | "| \(.[0].session) | \(mean(.cost) | dollars) | \(mean(.ms) / 1000 | round) s | \(mean(.turns) * 10 | round / 10) | \(map(.cost) | add | dollars) |")' "$work/sessions"

[ "$reviews" -eq 0 ] || [ "$(wc -l < "$work/cut")" -lt "$reviews" ] \
  || die "Every review was cut short, so the run measured nothing and writes no line; its tables are printed above."
[ -n "$line_file" ] || exit 0
jq -cs --slurpfile problems "$work/problems" --slurpfile unmatched "$work/unmatched" --slurpfile cut "$work/cut" --arg model "$model" --arg effort "$effort" --arg variant "$variant" \
  --argjson cases "$(($# - left_out))" --argjson left_out "$left_out" --arg head "$head" \
  --arg claude_code "$claude_code" --arg date "$(date -u +%F)" --arg run "${GITHUB_RUN_ID:-}" --argjson reviewers "$reviewers" \
  --arg set "$set" '
  {date: $date, run: ($run | tonumber? // null), commit: $head, claude_code: $claude_code, model: $model,
   effort: $effort, variant: $variant, set: $set, cases: $cases, left_out: $left_out,
   reviewers: [$reviewers[] as $reviewer
     | {reviewer: $reviewer, found: ($problems | map(select(.[$reviewer] == "found")) | length),
        missed: ($problems | map(select(.[$reviewer] == "missed")) | length),
        unmatched: ($unmatched | map(select(.reviewer == $reviewer)) | length),
        cut_short: ($cut | map(select(.reviewer == $reviewer)) | length)}],
   sessions: [group_by(.session)[]
     | {session: .[0].session, cost: (map(.cost) | add * 100 | round / 100), turns: (map(.turns) | add)}],
   unmatched_findings: $unmatched}' \
  "$work/sessions" > "$line_file" \
  || die "The run's line could not be written to $line_file, so it will not be recorded; its tables are printed above."
