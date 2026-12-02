#!/usr/bin/env bash
# Files a ticket that cuts each rule file `main` holds more than a tenth over its word budget, labelled `ready`.
# Usage: cut-rule-files.sh                   after a merge. A file with such a ticket open gets no second, and the third
#                                            for one file in a calendar month (UTC) is a proposal that waits for the owner.
#                                            It closes such a ticket whose file is back within its budget, unless the
#                                            ticket is labelled in-progress
#        cut-rule-files.sh count <yyyy-mm>   prints "<tickets> <file>" for each file such a ticket was opened for that month,
#                                            one closed as a duplicate apart
#        Needs GH_TOKEN (contents: read; issues: write). A failed call to GitHub exits 1 with a message, except one
#        that lists or closes the tickets to close: it says so on stderr, and the next merge tries again.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
die() { echo "$1" >&2; exit 1; }

# opened <yyyy-mm>: prints, one a line, the file of each such ticket the factory's two bots opened in that month,
# except one closed as a duplicate. Only the bots file one, and the issue template labels a stranger's ticket `factory`:
# two strangers' titles turned the next real ticket into a proposal (#812). Not open-issues.sh: it lists open issues
# only, and keeps writers' tickets. The title says "to budget" because "to its budget" takes the longest path past the
# 60 characters a ticket title may have.
bots='.user.type == "Bot" and (.user.login == "github-actions[bot]" or .user.login == "claude[bot]")'
opened() {
  local titles
  titles=$(gh api --method GET "repos/{owner}/{repo}/issues" -f state=all -f labels=factory -f since="$1-01T00:00:00Z" -f per_page=100 --paginate \
    --jq ".[] | select(.pull_request == null and (.created_at | startswith(\"$1\")) and .state_reason != \"duplicate\" and $bots) | .title") \
    || return 1
  sed -n 's/^Cut `\(.*\)` to budget$/\1/p' <<<"$titles"
}

if [ "${1:-}" = count ]; then
  [[ "${2:-}" =~ ^[0-9]{4}-(0[1-9]|1[0-2])$ ]] || die "Usage: cut-rule-files.sh count <yyyy-mm>"
  files=$(opened "$2") || die "Could not list the tickets opened in $2, so the tickets that cut a rule file are not counted."
  [ -z "$files" ] || sort <<<"$files" | uniq -c | sed -E 's/^ *([0-9]+) /\1 /'
  exit 0
fi
[ $# -eq 0 ] || die "Usage: cut-rule-files.sh | cut-rule-files.sh count <yyyy-mm>"

# The checkout is main before the merge, so the merged files are downloaded, as apply-setup.sh does.
tree=$(mktemp -d)
trap 'rm -rf "$tree"' EXIT
gh api "repos/{owner}/{repo}/tarball/main" | tar -xz --strip-components=1 -C "$tree" \
  || die "Could not download main from GitHub, so whether a rule file is over its word budget is not known, and no ticket was filed."
over=$(cd "$tree" && "$script_dir/check-rule-files.sh" --over) \
  || die "The list of rule files on main could not be read, so no ticket was filed: $over"

# Another change can bring a file back within its budget, and its ticket would ask the owner to approve work already done.
# A ticket whose file is still over its budget, if only by a tenth or less, stays open: it asks to cut the file to its budget.
met=$(gh api --method GET "repos/{owner}/{repo}/issues" -f state=open -f labels=factory -f per_page=100 --paginate \
    --jq ".[] | select(.pull_request == null and $bots and all(.labels[]; .name != \"in-progress\")) | \"\\(.number) \\(.title)\"") \
  || { echo "Could not list the open tickets that cut a rule file, so none was closed; the next merge tries again." >&2; met=""; }
while read -r number file; do
  budget=$(awk -v file="$file" '{ sub(/\r$/, "") } $1 ~ /^[0-9]+$/ && substr($0, length($1) + 2) == file { print $1; exit }' \
    "$tree/.tinyfactory/rule-files.txt")
  [ -n "$budget" ] && [ -f "$tree/$file" ] || continue
  words=$(wc -w < "$tree/$file" | tr -d ' ')
  [ "$words" -le "$budget" ] || continue
  if gh issue close "$number" --reason completed \
    --comment "\`$file\` holds $words words on \`main\`, and its budget in \`.tinyfactory/rule-files.txt\` is $budget words, so nothing is left to cut." >/dev/null; then
    echo "$file holds $words words and its budget is $budget: issue #$number was closed, as nothing is left to cut"
  else
    echo "Could not close issue #$number, though $file holds $words words and its budget is $budget; the next merge tries again." >&2
  fi
done < <(sed -n 's/^\([0-9]*\) Cut `\(.*\)` to budget$/\1 \2/p' <<<"$met")
[ -n "$over" ] || { echo "no rule file on main is over its word budget"; exit 0; }
# A build and two reviews cost more than the sessions that read a file a tenth over its budget spend on the extra words (#806).
awk '$1 * 10 <= $2 * 11 { print $3 " holds " $1 " words and its budget is " $2 ", a tenth over or less, so no ticket was filed" }' <<<"$over"
over=$(awk '$1 * 10 > $2 * 11' <<<"$over")
[ -n "$over" ] || exit 0

open=$("$script_dir/open-issues.sh" factory | jq -r '.[] | "\(.number) \(.title)"') \
  || die "Could not list the open tickets, so whether one already cuts a rule file is not known, and no ticket was filed."
month=$(date -u +%Y-%m)
before=$(opened "$month") \
  || die "Could not list the tickets opened in $month, so whether a rule file needs a proposal is not known, and no ticket was filed."

while read -r words budget file; do
  title="Cut \`$file\` to budget"
  held=$(awk -v title="$title" 'substr($0, length($1) + 2) == title { print $1; exit }' <<<"$open")
  if [ -n "$held" ]; then
    echo "$file holds $words words and its budget is $budget; issue #$held is open to cut it, so no second ticket was filed"
    continue
  fi
  proves="## How we will know it works
\`pnpm lint\` passes, and prints no line saying that \`$file\` is over its budget."
  if [ "$(grep -cxF -- "$file" <<<"$before" || true)" -ge 2 ]; then
    # The first line says what a person must do.
    body="Choose one of the two below and edit \"Change\" to say which, then add the \`ready\` label: nothing is built until then.

## Change
\`$file\` holds $words words on \`main\`, and its budget in \`.tinyfactory/rule-files.txt\` is $budget words. Two tickets opened in $month already cut it. A file cut this often has too small a budget, or too much is put into it. The owner chooses one:

- a larger budget, with its decision row;
- a split of the file, so that what only some tasks need is in a document those tasks read.

$proves"
    labels=(--label factory --label proposal)
    failed="Could not file the proposal for $file, over its word budget for the third time in $month; the next merge files it."
    filed="$file holds $words words and its budget is $budget, for the third time in $month: a proposal waits for the owner,"
  else
    body="## Change
\`$file\` holds $words words on \`main\`, and its budget in \`.tinyfactory/rule-files.txt\` is $budget words. Cut the file to its budget: move what only some tasks need to the document those tasks read, and delete what no agent needs to do its work well, to avoid a mistake or to save tokens (\`.claude/skills/write/SKILL.md\`, pattern 1). Do not raise the budget.

$proves"
    # ready at filing: start-waiting.sh, which merge-group.sh runs next, starts it in its turn.
    labels=(--label factory --label ready)
    failed="Could not file the ticket that cuts $file to its word budget; the next merge files it."
    filed="$file holds $words words and its budget is $budget: filed with ready, and its build starts when a slot is free,"
  fi
  url=$(gh issue create --title "$title" "${labels[@]}" --body "$body") || die "$failed"
  # Two runs at once both find no ticket open. When close-duplicate.sh fails, it says so and the ticket stays.
  first=$("$script_dir/close-duplicate.sh" "${url##*/}") || first=""
  if [ -n "$first" ]; then
    echo "$file holds $words words and its budget is $budget; another run filed issue #$first to cut it at the same time, so $url was closed"
    continue
  fi
  echo "$filed $url"
done <<<"$over"
