#!/usr/bin/env bash
# Prints what a merged ticket cost: Claude usage, Actions minutes, fix rounds and the time from `ready` to merged.
# Usage: ticket-cost.sh <pr-number> [sessions-dir]          four lines, for a comment on the ticket
#        ticket-cost.sh --json <pr-number> [sessions-dir]   every figure as one line of JSON, which measures.sh records
#        ticket-cost.sh --comment                           the four lines, for the line of JSON given on stdin
#        ticket-cost.sh --over-budget                       for that line: "Claude usage" or "Actions minutes" for each
#                                                           budget the ticket went over, and nothing for one within both
#        The usage and the minutes are given beside the budget .tinyfactory/budget.txt holds for the ticket's type.
#        ticket-cost.sh --month <yyyy-mm> [sessions-dir]    a table of the tickets whose pull request merged that month (UTC)
#        ticket-cost.sh --left issue|pr <number>            the dollars the ticket's budget has left after the sessions
#                                                           on the sessions branch, to the cent and one cent at least, or nothing
#                                                           for a ticket with no budget: what a session may spend
#        sessions-dir is a checkout of the sessions branch; without one each ticket's two folders are downloaded, and deleted at the end.
#        Needs GH_TOKEN (contents, pull-requests, issues and actions: read).
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
die() { echo "$1" >&2; exit 1; }
usage="Usage: ticket-cost.sh <pr-number> [sessions-dir] | --json <pr-number> [sessions-dir] | --comment | --over-budget | --month <yyyy-mm> [sessions-dir] | --left issue|pr <number>"

# tree <sha or branch> <type>: the SHA and path of each entry of that type. A listing GitHub interrupted is a failure.
tree() {
  gh api "repos/{owner}/{repo}/git/trees/$1" \
    --jq "if .truncated then error(\"truncated\") else .tree[] | select(.type == \"$2\") | \"\(.sha) \(.path)\" end"
}

# fetch <folder>: downloads the transcripts of that folder of the sessions branch, if the branch holds it. Two folders
# through gh, not the whole branch, which added about 26 seconds to each merge, nor a `git clone`, which needs a token the
# owner's shell lacks.
fetch() {
  local folder="$1" sha files path
  sha=$(awk -v folder="$folder" '$2 == folder { print $1 }' <<<"$folders")
  [ -n "$sha" ] || return 0
  files=$(tree "$sha" blob) \
    || die "Could not list $folder/ on the sessions branch, so what the agents' sessions cost is not known."
  mkdir -p "$sessions/$folder"
  while read -r sha path; do
    # run-facts.sh reads nothing else.
    case "$path" in *.json) ;; *) continue ;; esac
    gh api "repos/{owner}/{repo}/git/blobs/$sha" -H "Accept: application/vnd.github.raw+json" > "$sessions/$folder/$path" \
      || die "Could not download $folder/$path from the sessions branch, so what the agents' sessions cost is not known."
  done <<<"$files"
}

# budgets: each budget of .tinyfactory/budget.txt as "<type>\t<minutes>\t<dollars>". A line of another shape is a failure.
budgets() {
  awk '
    /^#/ || NF == 0 { next }
    NF != 3 || $2 !~ /^[0-9]+$/ || $3 !~ /^[0-9]+(\.[0-9]+)?$/ {
      print ".tinyfactory/budget.txt:" NR ": a line is \"<type> <minutes> <dollars>\", and this is not: " $0 > "/dev/stderr"
      bad = 1; next
    }
    { print $1 "\t" $2 "\t" $3 }
    END { exit bad }' "$script_dir/../budget.txt"
}

# cost_of <pr> [issue]: one pull request's figures as JSON, from run-facts.sh and GitHub.
#   issue is the ticket it closes, when the caller has read it.
cost_of() {
  local pr="$1" issue="${2:-}" facts branch listed named run more jobs="" events="" labels budgets=""
  if [ "$fetched" = yes ]; then
    # linked-issue.sh and run-facts.sh report their own read failures.
    [ -n "$issue" ] || issue=$("$script_dir/linked-issue.sh" "$pr") || exit 1
    fetch "pr-$pr"
    [ -z "$issue" ] || fetch "issue-$issue"
  fi
  facts=$("$script_dir/run-facts.sh" "$pr" "$sessions") || exit 1
  [ "$(jq -r '.merged_at // ""' <<<"$facts")" != "" ] \
    || die "Pull request #$pr is not merged, so what its ticket cost is not known yet."
  branch=$(jq -r .branch <<<"$facts")
  issue=$(jq -r '.issue // ""' <<<"$facts")

  # The runs for the pull request's branch, and those its transcripts name: GitHub's list of runs names a branch but no
  # ticket, and a build or fix round runs for main.
  listed=$(gh api --method GET "repos/{owner}/{repo}/actions/runs" -f branch="$branch" -f per_page=100 --paginate \
      --jq '.workflow_runs[].id') \
    || die "Could not list the workflow runs of $branch, so the Actions minutes of pull request #$pr are not known."
  named=$(jq -r '.agents[].file | capture("-run(?<id>[0-9]+)\\.json$") | .id' <<<"$facts")
  for run in $(printf '%s\n%s\n' "$listed" "$named" | sort -un); do
    more=$(gh api --method GET "repos/{owner}/{repo}/actions/runs/$run/jobs" -f filter=all -f per_page=100 --paginate \
        --jq '.jobs[] | [.run_id, .started_at // "", .completed_at // "", .conclusion // "", .workflow_name // "", .runner_id // 0, .runner_group_name // ""] | @tsv') \
      || die "Could not read the jobs of workflow run $run, so the Actions minutes of pull request #$pr are not known."
    jobs+="$more"$'\n'
  done

  # A stop can be flagged on the ticket, its pull request or both.
  # Every label, as the ticket's type is the one of its labels that has a budget.
  # shellcheck disable=SC2016
  labels='.[] | select(.event == "labeled" or .event == "unlabeled") | [$on, .event, .label.name, .created_at] | @tsv'
  if [ -n "$issue" ]; then
    events=$(gh api "repos/{owner}/{repo}/issues/$issue/events?per_page=100" --paginate --jq "\"ticket\" as \$on | $labels") \
      || die "Could not read the events of ticket #$issue, so when it was made \`ready\` is not known."
    more=$(gh api "repos/{owner}/{repo}/issues/$pr/events?per_page=100" --paginate --jq "\"pr\" as \$on | $labels") \
      || die "Could not read the events of pull request #$pr, so how often it stopped for a person is not known."
    events+=$'\n'"$more"
    budgets=$(budgets) || die "Could not read .tinyfactory/budget.txt, so the budget of ticket #$issue is not known."
  fi

  jq -cn --argjson facts "$facts" --arg events "$events" --arg jobs "$jobs" --arg budgets "$budgets" '
    def at: sub("\\.[0-9]+Z$"; "Z") | fromdate;
    # Each second from $from to $to goes to one kind: the first of build, fix and review running then.
    def split($from; $to):
      map(.from = ([.from, $from] | max) | .to = ([.to, $to] | min) | select(.to > .from)) as $in
      | ([$from, $to] + ($in | map(.from, .to)) | unique) as $at
      | reduce range(0; ($at | length) - 1) as $i ({build: 0, review: 0, fix: 0, waiting: 0};
          ([$in[] | select(.from <= $at[$i] and .to >= $at[$i + 1]) | .kind]) as $kinds
          | (["build", "fix", "review"] | map(select(. as $kind | $kinds | index($kind))) | .[0] // "waiting") as $kind
          | .[$kind] += $at[$i + 1] - $at[$i]);
    {implement: "build", fix: "fix", ci: "review", "approve-merge": "review"} as $kinds
    | [$events | split("\n")[] | select(. != "") | split("\t") | {on: .[0], event: .[1], label: .[2], at: (.[3] | at)}] as $labels
    # From the first `ready`: a second build is part of what the ticket took.
    | ($labels | map(select(.on == "ticket" and .event == "labeled" and .label == "ready") | .at) | min) as $ready
    | ($facts.merged_at | at) as $merged
    # The labels the ticket holds, and the budget of the one that has one: a ticket has one type.
    | ($labels | map(select(.on == "ticket")) | sort_by(.at)
        | reduce .[] as $e ([]; if $e.event == "labeled" then . + [$e.label] | unique else . - [$e.label] end)) as $held
    | [$budgets | split("\n")[] | select(. != "") | split("\t") | select(.[0] as $type | $held | index($type))
       | {type: .[0], minutes: (.[1] | tonumber), cost_usd: (.[2] | tonumber)}] as $budget
    # Unreadable, or ended with no result: run-facts.sh gives neither a cost.
    | ($facts.agents | map(select(.cost_usd != null))) as $read
    # A whole minute for each job, as GitHub bills it, and one still running counted to now: the merging job writes the
    # comment before it ends. Not the run-usage endpoint, which GitHub is closing down.
    # A job cancelled while it waited for a runner has a start and an end, and no runner: it is billed nothing.
    # So is a job on a runner the owner keeps, which stays here for the time it ran.
    | [$jobs | split("\n")[] | select(. != "") | split("\t") | select(.[3] != "skipped" and .[1] != "" and .[5] != "0")
       | {run: .[0], kind: $kinds[.[4]], from: (.[1] | at), to: ((if .[2] == "" then now | todate else .[2] end) | at),
          own: (.[6] != "" and .[6] != "GitHub Actions")}
       | select(.to > .from) | .minutes = (if .own then 0 else (.to - .from) / 60 | ceil end)] as $billed
    | {
      pr: $facts.pr, issue: $facts.issue, title: $facts.title, merged_at: $facts.merged_at,
      cost_usd: ($read | map(.cost_usd) | add // 0),
      # A transcript that continues the session of an earlier one is no new session.
      sessions: ($read | map(.session_id // .file) | unique | length),
      unread: (($facts.agents | length) - ($read | length)),
      models: ($read | map(.model // empty) | unique),
      # measures.sh records these and compares each session with the earlier ones of its agent.
      agents: ($read | map({role, turns, cost_usd, terminal_reason, context_tokens, weekly_utilization, weekly_utilization_at})),
      minutes: ($billed | map(.minutes) | add // 0),
      runs: ($billed | map(.run) | unique | length),
      fix_rounds: $facts.fix_rounds, owner_rounds: $facts.owner_rounds,
      budget: (if ($budget | length) == 1 then $budget[0] else null end),
      seconds: (if $ready == null then null else $merged - $ready end),
      split: (if $ready == null then null else $billed | map(select(.kind != null)) | split($ready; $merged) end),
      # A stop is needs-human added to the ticket or the pull request while neither had it.
      stops: (if $facts.issue == null then null else $labels | map(select(.label == "needs-human")) | sort_by(.at)
        | reduce .[] as $e ({on: [], stops: 0};
            if $e.event == "unlabeled" then .on -= [$e.on]
            else (if .on == [] then .stops += 1 else . end) | .on = (.on + [$e.on] | unique) end)
        | .stops end)
    }'
}

# left <issue> [pr]: what --left prints for that ticket, whose sessions are saved under issue-<issue> and pr-<pr>.
left() {
  local issue="$1" pr="${2:-}" labels budget response spent
  labels=$(gh issue view "$issue" --json labels --jq '.labels[].name') \
    || die "Could not read the labels of ticket #$issue, so its budget is not known."
  budget=$(budgets) || die "Could not read .tinyfactory/budget.txt, so the budget of ticket #$issue is not known."
  # Through the environment: the awk a Mac ships rejects a newline in a value given with -v.
  budget=$(LABELS="$labels" awk -F'\t' 'BEGIN { n = split(ENVIRON["LABELS"], held, "\n"); for (i = 1; i <= n; i++) has[held[i]] = 1 }
    has[$1] { print $3 }' <<<"$budget")
  # As the cost comment counts it: a ticket with no type, or two, has no budget.
  [ "$(grep -c . <<<"$budget")" = 1 ] || return 0
  if response=$(tree sessions tree 2>&1); then
    folders="$response"
  # A project whose first session is not saved yet has no sessions branch, and has spent nothing.
  elif [[ "$response" == *"HTTP 404"* ]]; then
    folders=""
  else
    echo "$response" >&2
    die "Could not list the folders of the sessions branch, so what ticket #$issue has spent is not known."
  fi
  fetch "issue-$issue"
  [ -z "$pr" ] || fetch "pr-$pr"
  spent=$("$script_dir/run-facts.sh" --spent "$sessions" "issue-$issue" ${pr:+"pr-$pr"}) || exit 1
  # Claude Code rejects an amount of 0, so a budget already spent leaves one cent, which the first reply spends.
  awk -v budget="$budget" -v spent="$spent" 'BEGIN { left = int((budget - spent) * 100 + 0.000001) / 100
    printf "%.2f\n", (left < 0.01 ? 0.01 : left) }'
}

# Spliced in front of the two jq programs that print, so a comment and a table row word a figure alike.
# shellcheck disable=SC2016
words='
  def plural(word): "\(.) \(word)" + (if . == 1 then "" else "s" end);
  def usd: (. * 100 | round) as $cents
    | "$\($cents / 100 | floor).\($cents % 100 | tostring | if length < 2 then "0" + . else . end)";
  def dollars: .cost_usd | usd;
  # A line of figures recorded before budgets began holds none.
  def over_cost: .budget != null and .cost_usd > .budget.cost_usd;
  def over_minutes: .budget != null and .minutes > .budget.minutes;
  def budget($over; amount): if .budget == null then ""
    elif $over then "; over the budget of \(.budget | amount) for a `\(.budget.type)` ticket"
    else "; the budget for a `\(.budget.type)` ticket is \(.budget | amount)" end;
  def unread: if .unread == 0 then ""
    else "; \(.unread | plural("more transcript")) gave no cost" end;
  def models: if (.models | length) == 0 then "not known" else .models | join(", ") end;
  def rounds: "\(.fix_rounds)" + (if .owner_rounds > 0 then ", and \(.owner_rounds) the owner asked for" else "" end);
  def took: if .seconds == null then (if .issue == null then "not known: the pull request closes no ticket" else "not known: the ticket was never labelled `ready`" end)
    else (.seconds / 60 | round) as $m
      | if $m < 60 then "\($m) min" elif $m < 1440 then "\($m / 60 | floor) h \($m % 60) min"
        else "\($m / 1440 | floor) d \($m % 1440 / 60 | floor) h" end end;'

lines() {
  jq -r "$words"'
    "- **Claude usage:** \(dollars) at API prices, in \(.sessions | plural("session")) on \(models)\(unread)\(budget(over_cost; dollars))",
    "- **Actions minutes:** \(.minutes), in \(.runs | plural("run"))\(budget(over_minutes; "\(.minutes) minutes"))",
    "- **Fix rounds:** \(rounds)",
    "- **Ready to merged:** \(took)"'
}

case "${1:-}" in
  --month)
    month="${2:-}"
    [[ "$month" =~ ^[0-9]{4}-(0[1-9]|1[0-2])$ ]] || die "$usage"
    sessions="${3:-}" ;;
  --json)
    [[ "${2:-}" =~ ^[0-9]+$ ]] || die "$usage"
    sessions="${3:-}" ;;
  --comment)
    lines 2>/dev/null | grep . || die "The figures on stdin are not a line ticket-cost.sh --json printed, so there is nothing to say of them."
    exit 0 ;;
  --left)
    [[ "${2:-}" =~ ^(issue|pr)$ && "${3:-}" =~ ^[0-9]+$ ]] || die "$usage"
    sessions=$(mktemp -d)
    trap 'rm -rf "$sessions"' EXIT
    if [ "$2" = issue ]; then
      left "$3"
    else
      # linked-issue.sh reports its own read failures; a pull request that closes no ticket has no budget.
      issue=$("$script_dir/linked-issue.sh" "$3") || exit 1
      [ -z "$issue" ] || left "$issue" "$3"
    fi
    exit 0 ;;
  --over-budget)
    over=$(jq -r "$words"'
      select((.cost_usd | type) == "number" and (.minutes | type) == "number")
      | "ok", (if over_cost then "Claude usage" else empty end), (if over_minutes then "Actions minutes" else empty end)' 2>/dev/null) \
      && [ -n "$over" ] \
      || die "The figures on stdin are not a line ticket-cost.sh --json printed, so whether they are over a budget is not known."
    sed 1d <<<"$over"
    exit 0 ;;
  "" | -*) die "$usage" ;;
  *)
    [[ "$1" =~ ^[0-9]+$ ]] || die "$usage"
    sessions="${2:-}" ;;
esac

fetched=no
if [ -z "$sessions" ]; then
  fetched=yes
  sessions=$(mktemp -d)
  trap 'rm -rf "$sessions"' EXIT
  folders=$(tree sessions tree) \
    || die "Could not list the folders of the sessions branch, so what the agents' sessions cost is not known."
fi

case "$1" in
  --json) cost_of "$2"; exit ;;
  --month) ;;
  *)
    cost=$(cost_of "$1") || exit 1
    lines <<<"$cost"
    exit 0 ;;
esac

# Every closed pull request, paged: GitHub's search caps its results at fewer than a busy month's merges.
merged=$(gh api "repos/{owner}/{repo}/pulls?state=closed&per_page=100" --paginate \
    --jq ".[] | select((.merged_at // \"\") | startswith(\"$month\")) | .number") \
  || die "Could not list the pull requests merged in $month, so what its tickets cost is not known."
rows=""
for pr in $(sort -n <<<"$merged"); do
  issue=$("$script_dir/linked-issue.sh" "$pr") || exit 1
  [ -n "$issue" ] || continue
  cost=$(cost_of "$pr" "$issue") || exit 1
  rows+="$cost"$'\n'
done
jq -rn --arg rows "$rows" --arg month "$month" "$words"'
  [$rows | split("\n")[] | select(. != "") | fromjson]
  | if length == 0 then "No ticket had its pull request merged in \($month)."
    else "| Ticket | Claude usage | Sessions | Model | Actions minutes | Runs | Fix rounds | Ready to merged |",
         "|---|---|---|---|---|---|---|---|",
         (.[] | "| #\(.issue) \(.title | gsub("\\|"; "\\|")) | \(dollars)\(unread) | \(.sessions) | \(models) | \(.minutes) | \(.runs) | \(rounds) | \(took) |") end'
