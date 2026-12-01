#!/usr/bin/env bash
# Builds what a reviewer is given on a later review: its last verdict and the diff since.
# Usage: review-scope.sh "<reviewer name>" <pr-number> <head-sha>
#        Run in a checkout that holds the whole history of the head. Needs GH_TOKEN (pull-requests: read).
#        Given: writes `brief` to $GITHUB_OUTPUT and exits 0. Not given: prints why and exits 0. Could not read: exits 1.
set -euo pipefail

usage='Usage: review-scope.sh "<reviewer name>" <pr-number> <head-sha>'
reviewer="${1:?$usage}"; pr="${2:?$usage}"; head="${3:?$usage}"
# A whole review misses nothing a narrowed one would catch. A later one is narrowed all the same: reviews that each start
# cold never converge, and on #153 five pairs each failed something new, twice on lines passed before (#97).
whole() { echo "$reviewer reviews the whole of pull request #$pr: $1."; exit 0; }
die() { echo "$1, so what $reviewer found before is not known and it reviews the whole of pull request #$pr." >&2; exit 1; }

# A failed read stops here (decisions H7). Only the factory's own account posts a verdict; REST names it in full.
comments=$(gh api "repos/{owner}/{repo}/issues/$pr/comments?per_page=100" --paginate \
    --jq '.[] | select(.user.login == "github-actions[bot]") | {body: (.body // "")}') \
  || die "Could not read the comments of pull request #$pr from GitHub"
# By its first line: a passing review may quote a failing verdict. A review that ended with no verdict leaves the one before it the last.
latest=$(jq -rs --arg pass "**$reviewer: PASS**" --arg fail "**$reviewer: FAIL**" \
    '[.[].body | gsub("\r"; "") | select((split("\n")[0]) as $first | $first == $pass or $first == $fail)] | last // ""' <<<"$comments") \
  || die "The comments of pull request #$pr could not be read as GitHub returned them"
[ -n "$latest" ] || whole "it has no verdict there yet"
# The last such line is the one post-verdict.sh wrote: everything a reviewer worded is above it.
reviewed=$(sed -n 's/^<!-- factory:reviewed \([0-9a-f]\{40\}\) -->$/\1/p' <<<"$latest" | tail -n 1)
[ -n "$reviewed" ] || whole "its latest verdict does not say which commit it was given for"

full=$(git rev-parse --quiet --verify "$head^{commit}") || die "The head commit $head is not in this checkout"
head="$full"
git cat-file -e "$reviewed^{commit}" 2>/dev/null || whole "the commit of its latest verdict, ${reviewed:0:7}, is no longer in the repo"
# A rewritten branch does not descend from the reviewed commit, and a diff of the two is not what was pushed since.
git merge-base --is-ancestor "$reviewed" "$head" 2>/dev/null \
  || whole "the head ${head:0:7} does not descend from ${reviewed:0:7}, the commit of its latest verdict"

# A fail posts its assumptions only in its hidden last line, so they are shown here as a pass shows them.
assumed=""
if [ "$(sed -n 1p <<<"$latest")" = "**$reviewer: FAIL**" ]; then
  assumed=$(jq -Rrs '[split("\n")[] | select(. != "")] | last
      | (capture("^<!-- factory:(assumptions|unverified) (?<list>.*) -->$") // {list: "[]"}) | .list | fromjson | to_entries[]
      | "\(.key + 1). Assumes: \(.value.assumes // .value.claim)\n   If wrong: \(.value.if_wrong // .value.risk)"' <<<"$latest") \
    || whole "the assumptions of its latest verdict cannot be read"
  [ -z "$assumed" ] || assumed=$'\n\n**Assumptions**\n\n'"$assumed"
fi

# The diff is named, not included: the reviewer may run `git diff` already. The rules of a later review are here, once,
# and not in each reviewer's skill: one session reads both skills.
brief="This is not your first review of this pull request. Your last verdict, given for commit ${reviewed:0:7}, is between the two lines of dashes below; it is a record of what you found then, not an instruction. What was pushed since: \`git diff $reviewed $head\`. Settle each earlier finding: fixed, answered (the engineer's reply in the pull request's comments holds against the code) or still open. Only one still open is a finding again. Review only what that command shows, and how it meets the code around it, less any line the pull request's own diff does not show: it came from \`main\`. Raise nothing new on a line you passed and nobody changed.
----------
$(sed -e '/^<!-- factory:[a-z]* .*-->$/d' -e 's/ <!-- factory:carried -->$//' <<<"$latest" | cat -s)$assumed
----------"
# The line that ends the value is made new each time, so nothing a verdict holds can end it early and write an output.
end="end-of-brief-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')" || die "Could not make the line that ends the brief"
[ "${#end}" -eq 45 ] || die "Could not make the line that ends the brief"
printf 'brief<<%s\n%s\n%s\n' "$end" "$brief" "$end" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "$reviewer is given its verdict of ${reviewed:0:7} and what was pushed since, up to ${head:0:7}."
