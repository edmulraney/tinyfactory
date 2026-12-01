#!/usr/bin/env bash
# The last step of a build or a fix round: keeps work that was not handed over, says where it is and asks for a person.
# Usage: flag-unfinished.sh build <issue-number> <execution-file> [at-limit]
#        flag-unfinished.sh fix   <pr-number>    <execution-file> <head-before> [counted]
#        The execution file is the last session's saved result, read for the cause.
#        `at-limit` is `true` for a job stopped at its time limit: the build restarts, or the second in a row asks a person.
#        `counted` is what begin-fix-round.sh wrote: `false` says the round is the owner's, `start-checks` that it pushes nothing.
#        Needs GH_TOKEN (issues, pull requests, contents and actions: write) and GITHUB_REPOSITORY.
#        A failed GitHub call exits 1 with a message; work already pushed stays pushed.
set -euo pipefail

kind="$1"; number="$2"; file="${3:-}"
script_dir="$(cd "$(dirname "$0")" && pwd)"

die() { echo "$1" >&2; exit 1; }

case "$kind" in
  build)
    what="issue #$number"; at_limit="${4:-}"
    # Open and no draft, which is still being built; one closed before a rebuild is not this build's.
    tries=0
    # GitHub answers UNKNOWN for `mergeable` until some time after a push, so the read is retried a few times.
    while :; do
      ready=$(gh pr list --state open --json number,headRefName,isDraft,mergeable --jq ".[] | select(.isDraft | not) | select(.headRefName | test(\"^[a-z]+/$number-\")) | \"\(.number) \(.mergeable)\"") \
        || die "The pull requests could not be read from GitHub, so it is not known whether one is ready for review for issue #$number."
      tries=$((tries + 1))
      if ! grep -q ' UNKNOWN$' <<<"$ready" || [ "$tries" -ge 6 ]; then break; fi
      sleep 5
    done
    if [ -n "$ready" ]; then
      echo "handed over: a pull request is ready for review for issue #$number"
      # One marked ready while it conflicts gets no ci run, so nothing would send it back for a fix.
      while read -r pr state; do
        case "$state" in
          CONFLICTING)
            "$script_dir/start-fix-round.sh" "$pr" \
              || die "Pull request #$pr is ready for review and conflicts with its base, and no fix round could be started for it: it waits with no checks until a person acts." ;;
          UNKNOWN) echo "GitHub has not said whether pull request #$pr conflicts with its base; if it does, the next merge starts its fix round" ;;
        esac
      done <<<"$ready"
      exit 0
    fi
    labels=$(gh issue view "$number" --json labels --jq '[.labels[].name] | join(" ")') \
      || die "Issue #$number could not be read from GitHub, so it is not known whether the engineer stopped on purpose."
    stopped=""
    case " $labels " in
      *" needs-human "*)
        gh issue edit "$number" --remove-label in-progress >/dev/null \
          || die "Could not take in-progress off issue #$number."
        stopped="flagged issue #$number" ;;
      *" in-progress "*) ;;
      # start-build.sh took ready off, so only wait-for-ticket.sh leaves it without in-progress.
      *" ready "*) stopped="left issue #$number to wait for the ticket it needs" ;;
    esac
    if [ -n "$stopped" ]; then
      echo "the engineer stopped on purpose and $stopped"
      # The place it gave back goes to a ticket that waits.
      "$script_dir/start-waiting.sh" \
        || die "Issue #$number gave its place back, and the tickets that wait with ready were not all started; each is started when a place next frees."
      exit 0
    fi
    ;;
  fix)
    what="pull request #$number"; before="${4:-}"; counted="${5:-true}"
    pull=$(gh pr view "$number" --json headRefOid,labels --jq '"\(.headRefOid) \([.labels[].name] | index("waits-for-main") != null)"') \
      || die "Pull request #$number could not be read from GitHub, so it is not known whether a fix was pushed."
    read -r head marked <<<"$pull"
    if [ "$head" != "$before" ]; then echo "handed over: a fix was pushed to pull request #$number"; exit 0; fi
    # A round to start the checks pushes nothing: it hands over a ci run of the head that runs its jobs.
    if [ "$counted" = start-checks ]; then
      run=$("$script_dir/ci-run.sh" "$head" databaseId) \
        || die "The ci runs for ${head:0:7}, the head of pull request #$number, could not be listed, so it is not known whether its checks were started."
      if [ -n "$run" ]; then echo "handed over: the checks of pull request #$number were started"; exit 0; fi
    fi
    ;;
  *) echo "usage: flag-unfinished.sh build <issue-number> <execution-file> | fix <pr-number> <execution-file> <head-before>" >&2; exit 2 ;;
esac

ended=""; cause=""; resets=""; answer=""
while IFS='=' read -r name value; do
  case "$name" in ended) ended=$value ;; cause) cause=$value ;; resets) resets=$value ;; answer) answer=$value ;; esac
done < <("$script_dir/session-outcome.sh" "$file")

# kept: `branch` (the work is on a branch on GitHub), `nothing` (there was none), or `lost`.
kept=nothing; branch=""
if branch=$("$script_dir/keep-work.sh" "$what"); then
  if [ -n "$branch" ]; then
    kept=branch
    # A fix round's branch was on GitHub before the round: it holds work only with a commit the round began without.
    if [ "$kind" = fix ] && git merge-base --is-ancestor HEAD "$before" 2>/dev/null; then kept=nothing; fi
  fi
else
  kept=lost
fi

run_link=""
[ -z "${GITHUB_RUN_ID:-}" ] || run_link=" See $GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
lost="What the engineer had could not be pushed, and is lost with the runner."
# A build or round the usage limit ended waits for the reset and not for a person.
# A time that could not be recorded holds nothing, so a person is asked as for any other ending.
until=""
[ -z "$resets" ] || until=$("$script_dir/usage-limit.sh" hold "$resets") || until=""

# Each comment's first line says what a person must do.
if [ "$kind" = build ]; then
  # With ready, the ticket waits as one refused a place does, and usage-limit.sh starts it.
  again="Add the \`ready\` label again:"; label=needs-human
  [ -z "$until" ] || { again="Nothing to do: after the Claude usage limit resets on $until,"; label=ready; }
  # Another build would be given what the budget has left, which is nothing.
  [ "$ended" != budget_exhausted ] \
    || again="Decide whether this ticket is worth more than the budget \`.tinyfactory/budget.txt\` sets for its type, and if it is, raise that budget. Then add the \`ready\` label again:"
  # A build stopped at its time limit restarts without asking anyone; the second in a row asks to split the ticket.
  marker=""; split=""
  if [ "$at_limit" = true ] && [ -z "$until" ]; then
    cause="the job reached its time limit"; marker="<!-- factory:time-limit -->"
    # The timeline holds each such ending's comment and each build's start, in order.
    # The marker counts only in the factory's own comment, named in full (decisions U563l).
    earlier=$(gh api "repos/{owner}/{repo}/issues/$number/timeline?per_page=100" --paginate \
        --jq ".[] | if .event == \"commented\" and .user.login == \"github-actions[bot]\" and ((.body // \"\") | contains(\"$marker\")) then \"limit\"
          elif .event == \"labeled\" and .label.name == \"in-progress\" then \"build\" else empty end") \
      || die "The timeline of issue #$number could not be read from GitHub, so it is not known whether its last build stopped at the time limit too. It keeps in-progress until \`flag-idle.sh\` flags it."
    if awk '$1 == "limit" { at_limit = 1; builds = 0 } $1 == "build" { builds++ } END { exit !(at_limit && builds <= 1) }' <<<"$earlier"; then
      split="Split this ticket into smaller tickets: two builds in a row reached the job's time limit, so it is too large for one session."
    else
      again="Nothing to do: the factory builds this ticket again when a place is free, and"; label=ready
    fi
  fi
  case "$kept" in
    branch)
      todo="$again the next build starts from the branch \`$branch\`."
      message="What the engineer had is on the branch \`$branch\`, unfinished and unverified; its pull request, if it has one, is still a draft." ;;
    nothing)
      todo="$again the build starts again from the beginning."
      message="There was no work to keep: the engineer had not started a branch, or had changed nothing on it." ;;
    lost)
      todo="$again the build starts again from the beginning."
      message=$lost ;;
  esac
  gh issue comment "$number" --body "${split:-$todo}

The build ended with no pull request ready for review: $cause. $message$run_link${marker:+$'\n'$marker}" >/dev/null \
    || die "Could not comment on issue #$number: the build ended with no pull request ready for review ($cause)."
  gh issue edit "$number" --add-label "$label" --remove-label in-progress >/dev/null \
    || die "Could not add $label to issue #$number."
  echo "the build ended with no pull request ready for review: $cause"
  # The place goes to a ticket that waits, when the ending was this ticket's own.
  # A build that restarts is started here, as any ticket that waits with ready is.
  [ -z "$marker" ] || ended=time_limit
  case "$ended" in
    completed|max_turns|time_limit|budget_exhausted)
      "$script_dir/start-waiting.sh" \
        || echo "Issue #$number gave its place back, and the tickets that wait with ready were not all started; each is started when a place next frees." >&2 ;;
    *) echo "no waiting ticket was started: its build could end the same way" ;;
  esac
  # So that a retro learns from it, unless its session would meet the same limit.
  [ "$ended" = usage_limit ] && [ "$kept" != lost ] && exit 0
  exit 1
fi

fix_page=$("$script_dir/workflow-page.sh" fix.yml pr="$number")
# Work kept on the branch has no failed check for a round to begin from, so that ending still asks for a person.
if [ -n "$until" ] && [ "$kept" != branch ]; then
  # It tells the pull request, and exits 0 only if the limit no longer holds.
  waits=$("$script_dir/usage-limit.sh" wait "$number" "a new fix round") \
    || die "The fix round on pull request #$number pushed nothing ($cause), and its place could not be kept: after $until, start a new fix round on $fix_page."
  if [ -n "$waits" ]; then
    echo "the fix round pushed nothing: $cause; $waits"
    # Work lost is the factory's failure.
    [ "$kept" != lost ]
    exit
  fi
fi
after="${until:+ after $until}"
again="Start a new fix round$after on $fix_page."
asks_person=true
case "$kept" in
  branch)
    todo="Submit a \"Request changes\" review$after saying what is left to do: the engineer carries on from the branch in a fix round that is not one of the three."
    message="The fix round ended without handing over a fix: $cause. What the engineer had is on the branch \`$branch\`, unfinished and unverified; no checks ran on it." ;;
  lost)
    todo=$again
    message="The fix round ended without handing over a fix: $cause. $lost" ;;
  nothing)
    if [ "$ended" = completed ] && [ "$marked" = true ]; then
      # Flagged all the same, so that it holds no place while it waits.
      todo="Nothing to do: the next merge to \`main\` tests this pull request again."
      message="The fix round pushed nothing: the engineer labelled this pull request \`waits-for-main\`, as what failed lies outside it, and the comment above says what it waits for."
      asks_person=false
    elif [ "$ended" = completed ] && [ "$counted" = start-checks ]; then
      # The answer this round's engineer is told to give says the checks are running, and none is.
      todo="Convert this pull request to a draft, then mark it ready for review: that starts its checks."
      message="The fix round to start the checks started none: no ci run of ${head:0:7}, the last commit of this pull request, ran its jobs."
    elif [ "$ended" = completed ]; then
      # The engineer stopped on purpose, so its answer says what it needs.
      todo=${answer:-"Read the engineer's comment above, then submit a \"Request changes\" review saying what to change: that starts a fix round that is not one of the three."}
      message="The fix round pushed nothing: the engineer ended the session with no change to the pull request, which is as the checks and reviews last saw it. If the findings were rebutted, the reasons are in the comments above."
    else
      todo=$again
      message="The fix round ended without pushing a fix: $cause. The engineer left no work to keep, and the pull request is as the checks and reviews last saw it."
    fi ;;
esac
# A new round would be given what the budget has left, which is nothing.
[ "$ended" != budget_exhausted ] \
  || todo="Decide whether this pull request is worth more than the budget \`.tinyfactory/budget.txt\` sets for its ticket's type, and if it is, raise that budget. $todo"
gh pr comment "$number" --body "$todo

$message$run_link" >/dev/null \
  || die "Could not comment on pull request #$number: the fix round pushed nothing ($cause)."
gh pr edit "$number" --add-label needs-human >/dev/null \
  || die "Could not add needs-human to pull request #$number."
# The owner's round took `needs-human` off the ticket as it began.
[ "$counted" != false ] || "$script_dir/flag-ticket.sh" "$number" || exit 1
echo "the fix round pushed nothing: $cause"
# The engineer's own stop for a person fails no job, so no failed job starts its retro; the owner's round gets its
# retro at the merge.
if [ "$ended" = completed ] && [ "$kept" != lost ] && [ "$asks_person" = true ] && [ "$counted" != false ]; then
  gh workflow run retro.yml -f pr="$number" >/dev/null \
    || die "The fix round on pull request #$number pushed nothing and a person was asked, but the retro could not be started."
fi
# Any ending but the engineer's own or the usage limit's, and any work lost, is the factory's failure.
{ [ "$ended" = completed ] || [ "$ended" = usage_limit ]; } && [ "$kept" != lost ]
