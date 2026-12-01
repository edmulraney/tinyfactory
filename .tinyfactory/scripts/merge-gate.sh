#!/usr/bin/env bash
# The merge gate: queues a pull request both reviews passed, or holds it for the owner when only they may decide it.
# Usage: merge-gate.sh <pr-number> <head-sha> <owner-login>
#        Needs GH_TOKEN (pull-requests, issues and actions: write; contents: read) and, when set, BOARD_TOKEN, by which
#        start-waiting.sh reads the order of the board. Run from the root of main's checkout.
set -euo pipefail

pr="$1"; head="$2"; owner="$3"
script_dir="$(cd "$(dirname "$0")" && pwd)"
. "$script_dir/shipping.sh"

# What the pull request changes is read from git: GitHub rejects the whole diff of a very large pull request.
# GitHub keeps the pull request's last commit at this ref.
# A run that an older ci.yml started checks out main's last commit alone, so the rest is fetched too.
whole=()
[ "$(git rev-parse --is-shallow-repository)" = false ] || whole=(--unshallow)
retry git fetch --quiet ${whole[@]+"${whole[@]}"} origin "refs/pull/$pr/head" \
  || not_merged "GitHub did not return this pull request's commits, so what it changes is not known"
# Read on a line of its own (decisions H7).
# A moved file is listed at the path it left too: to the installer, a workflow moved away is a workflow change.
base=$(git merge-base HEAD "$head") && files=$(git diff --no-renames --name-only "$base" "$head") \
  || not_merged "Git could not list the files this pull request changes, so whether it needs a person is not known"
git cat-file -e "$base:.tinyfactory" 2>/dev/null || ! git cat-file -e "$base:factory" 2>/dev/null || not_merged "this pull request branched from \`main\` before the factory moved to \`.tinyfactory/\`, so no rule of the gate names the paths it changes. Merge \`main\` into it"   # until no open pull request branched before the move (#734)
# Any end of protected-paths.sh but a clean "none" is a change to the factory's files. In a script, so that it is tested:
# written in a workflow, a file list GitHub failed to give read as no protected path (#67).
if protected=$("$script_dir/protected-paths.sh" <<<"$files"); then touches=false; else touches=true; fi
# The installer that runs is the installed copy, and an older one rejects what nobody approved.
behind=false
if grep -q '^\.tinyfactory/workflows/' <<<"$files" \
    && ! cmp -s .tinyfactory/workflows/install-workflows.yml .github/workflows/install-workflows.yml; then
  behind=true
fi

reviews=$(retry gh pr view "$pr" --json reviews) \
  || not_merged "GitHub did not return this pull request's reviews, so whether the owner approved it or sent it back is not known"
# The commit the owner's latest review approved, if it approves. The gate runs again for a commit already approved.
approved=$(jq -r --arg owner "$owner" \
  '[.reviews[] | select(.author.login == $owner)] | last | select(.state == "APPROVED") | .commit.oid // ""' <<<"$reviews")
# An approval stands over commits that only merge main, unless an older installer runs: the owner otherwise approved
# one unchanged change again after each fix round that merged main (#409, #422).
# stale: why an approval of an older commit does not stand, for the owner who is asked again.
stale=""
if [ -n "$approved" ] && [ "$approved" != "$head" ] && [ "$behind" = false ]; then
  status=0
  why=$("$script_dir/only-merged-main.sh" "$approved" "$head" HEAD 2>&1) || status=$?
  case "$status" in
    0) approved="$head" ;;
    1) stale="$why" ;;
    *) echo "$why" >&2
       not_merged "Git could not compare this pull request's change with the one the owner approved at ${approved:0:7}, so whether that approval still stands is not known" ;;
  esac
fi
if [ "$approved" = "$head" ]; then
  exec "$script_dir/merge-queue.sh" add "$pr" "$head"
fi
# A review that only comments is no verdict, and dismissing a review withdraws its request.
sent_back=$(jq -r --arg owner "$owner" \
  '[.reviews[] | select(.author.login == $owner and .state != "COMMENTED" and .state != "PENDING")] | last | .state == "CHANGES_REQUESTED"' <<<"$reviews")

issue=$(retry "$script_dir/linked-issue.sh" "$pr") \
  || not_merged "GitHub did not return this pull request's description, so the ticket it closes is not known"
# undoes_button_merge: whether the pull request only restores what main held before a merge the owner made with
# GitHub's merge button, which needs no approval: it restores what the rules already let onto main, and waiting for the
# owner would leave main failing meanwhile. The installer runs the same test.
undoes_button_merge() {
  local ticket taken merge commit paths path
  [ -n "$issue" ] || return 1
  ticket=$(retry gh issue view "$issue" --json title,author) \
    || not_merged "GitHub did not return ticket #$issue, so whether this pull request takes back a merge made with the merge button is not known"
  # Only a workflow files a ticket as `app/github-actions`, and revert.sh titles it so.
  [ "$(jq -r .author.login <<<"$ticket")" = app/github-actions ] || return 1
  [[ "$(jq -r .title <<<"$ticket")" =~ ^"Take back the button merge of pull request #"([0-9]+)$ ]] || return 1
  taken="${BASH_REMATCH[1]}"
  merge=$(retry gh pr view "$taken" --json mergedBy,mergeCommit) \
    || not_merged "GitHub did not say who merged pull request #$taken, so whether this pull request takes back a merge made with the merge button is not known"
  [ "$(jq -r '.mergedBy.login // ""' <<<"$merge")" = "$owner" ] || return 1
  commit=$(jq -r '.mergeCommit.oid // ""' <<<"$merge")
  [ -n "$commit" ] || return 1
  paths=$(git -c core.quotePath=false diff --no-renames --name-only "$base" "$head" \
    && git -c core.quotePath=false diff --no-renames --name-only "$commit^" "$commit") && [ -n "$paths" ] || return 1
  # Nothing has changed a file since that merge, and each goes back to what main held before it.
  while IFS= read -r path; do
    [ "$(git ls-tree "$base" -- "$path")" = "$(git ls-tree "$commit" -- "$path")" ] \
      && [ "$(git ls-tree "$head" -- "$path")" = "$(git ls-tree "$commit^" -- "$path")" ] || return 1
  done <<<"$paths"
}
# owner_part <commit> <other commit>: what only the owner decides in the pull request at <commit>: for each such file,
# the lines owner-decides.sh prints, then the file's tree entry, or its diff when main changed the file between the two
# commits' bases.
owner_part() {
  local from other names path change lines
  from=$(git merge-base HEAD "$1") && other=$(git merge-base HEAD "$2") \
    && names=$(git diff --no-renames --name-only "$from" "$1") || return 1
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    change=$(git --literal-pathspecs diff --no-color --no-ext-diff --no-textconv --no-renames --binary --unified=3 "$from" "$1" -- "$path") \
      || return 1
    if ! lines=$("$script_dir/owner-decides.sh" <<<"$change" 2>&1); then
      printf '%s\n' "$lines"
      if [ "$(git --literal-pathspecs ls-tree "$from" -- "$path")" = "$(git --literal-pathspecs ls-tree "$other" -- "$path")" ]; then
        git --literal-pathspecs ls-tree "$1" -- "$path" || return 1
      else
        sed -E -e '/^index [0-9a-f]+\.\.[0-9a-f]+( [0-7]+)?$/d' -e 's/^@@ -[0-9,]+ \+[0-9,]+ @@.*$/@@/' <<<"$change"
      fi
    fi
  done <<<"$names"
}
hold=""; shown=""
if [ "$touches" = true ]; then
  factory=false
  [ -z "$issue" ] || factory=$(retry gh issue view "$issue" --json labels --jq '[.labels[].name] | index("factory") != null') \
    || not_merged "GitHub did not return the labels of ticket #$issue, so whether it is a \`factory\` ticket, which may change the factory's files, is not known"
  # Only a `factory` ticket may change the factory's files, and nothing but this hold enforces it.
  [ "$factory" = true ] || { hold="changes files only a \`factory\` ticket may change, and it closes none"; shown="$protected"; }
fi
if [ -z "$hold" ]; then
  # Asked of every pull request: the product's bar is held on any type of ticket (decisions M272e).
  diff=$(git diff "$base" "$head") \
    || not_merged "Git could not read this pull request's diff, so whether it changes what only the owner may decide is not known"
  # Any end of owner-decides.sh but a clean "nothing" holds the pull request (decisions M272a).
  status=0
  shown=$("$script_dir/owner-decides.sh" <<<"$diff" 2>&1) || status=$?
  if [ "$status" -ne 0 ] && ! undoes_button_merge; then
    # An approval of an older commit stands when the owner's part reads the same at both: never
    # one that followed "Request changes", which covers every file, nor one of a workflow change,
    # which the installer would not carry.
    if [ "$status" -eq 1 ] && git cat-file -e "$approved^{commit}" 2>/dev/null && ! grep -q '^\.tinyfactory/workflows/' <<<"$files" \
        && [ "$(jq -r --arg owner "$owner" 'any(.reviews[]; .author.login == $owner and .state == "CHANGES_REQUESTED")' <<<"$reviews")" = false ]; then
      was=$(owner_part "$approved" "$head") && now=$(owner_part "$head" "$approved") \
        || not_merged "Git could not read what only the owner decides at ${approved:0:7} and at ${head:0:7}, so whether the approval of ${approved:0:7} still stands is not known"
      if [ "$was" = "$now" ]; then
        exec "$script_dir/merge-queue.sh" add "$pr" "$head"
      fi
      stale="what only the owner decides does not read the same at ${head:0:7} as at ${approved:0:7}"
    fi
    hold="changes what only the repo owner may decide"
  elif [ "$behind" = true ]; then
    hold="changes a workflow while the installer that runs is not yet the one \`main\` holds, and that one may refuse a change nobody approved"
    shown=$(grep '^\.tinyfactory/workflows/' <<<"$files")
  fi
fi
if [ -z "$hold" ] && [ "$sent_back" != true ]; then
  exec "$script_dir/merge-queue.sh" add "$pr" "$head"
fi

# Each reviewer's latest verdict counts, and its list is the hidden last line of it.
# A verdict from before the install holds `unverified` claims in three parts.
# A verdict is the factory's own comment, and the REST list names its account in full (decisions U563l).
verdicts=$(retry gh api "repos/{owner}/{repo}/issues/$pr/comments?per_page=100" --paginate \
    --jq '.[] | select(.user.login == "github-actions[bot]") | {body: (.body // "")}') \
  || not_merged "GitHub did not return this pull request's comments, so the reviewers' assumptions cannot be shown to the owner"
assumptions=$(jq -rs '
  reduce (.[].body | select(test("^\\*\\*[^*\n]+: (PASS|FAIL)\\*\\*"))) as $body ({};
    .[$body | capture("^\\*\\*(?<who>[^*\n]+): ").who] =
      [$body | [split("\n")[] | select(. != "")] | last
       | capture("^<!-- factory:(assumptions|unverified) (?<list>.*) -->$") | .list | fromjson | .[]])
  | to_entries[] | .key as $reviewer | .value[]
  | "- **\($reviewer):** Assumes: \(.assumes // .claim)\n  If wrong: \(.if_wrong // .risk)"' <<<"$verdicts") \
  || not_merged "The reviewers' assumptions could not be read from their verdicts, so the owner cannot be shown them"
[ -z "$assumptions" ] || assumptions="**Before you approve, what the reviewers could not check:**"$'\n\n'"$assumptions"$'\n\n'
# The first line says what a person must do.
if [ -n "$hold" ]; then
  older=""
  [ -z "$approved" ] || older="The owner approved an older commit, \`${approved:0:7}\`, and that approval does not count for \`${head:0:7}\`${stale:+: $stale}."$'\n\n'
  body=$(printf 'Approve this pull request: it merges as soon as the repo owner approves.\n\n%s%sBoth reviews passed, but this pull request %s:\n\n```\n%s\n```\n' "$older" "$assumptions" "$hold" "$shown")
else
  body="Approve this pull request, or submit a \"Request changes\" review: an approval merges it, and a review sends it back to its engineer.

${assumptions}Both reviews passed, but the repo owner asked for changes to this pull request, so only they can say it is now right."
fi
retry gh pr comment "$pr" --body "$body" >/dev/null
retry gh pr edit "$pr" --add-label needs-human >/dev/null
# The build is over; what is left is a person's decision, so the ticket is no longer in progress.
[ -z "$issue" ] || retry gh issue edit "$issue" --remove-label in-progress --add-label needs-human >/dev/null
# It no longer holds a place, so a waiting ticket can take it.
"$script_dir/start-waiting.sh" || {
  echo "Pull request #$pr waits for the owner, and the tickets that wait with ready were not all started; each is started when a place next frees." >&2
  exit 1
}
