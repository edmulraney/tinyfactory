#!/usr/bin/env bash
# Decides, in refine.yml, whether Peta runs for an idea, and writes what she reads to a file.
# Usage: start-refine.sh <issue-number> <owner-login> <file> [comment-id] [label]
#        The comment is the one that started the run; with none, the label did.
#        A `ready` label the owner added to the idea is their "go" to Peta's proposal, whatever started the run:
#        it comes off the idea, the idea is told the proposal is accepted, and the file ends with it. On an idea
#        with no proposal it accepts nothing, and the idea is notified.
#        The file holds the usage section of the weekly page too, when the page has one.
#        Writes start=true or start=false to GITHUB_OUTPUT. Needs GH_TOKEN (issues and contents: write) and GITHUB_REPOSITORY.
set -euo pipefail

usage="Usage: start-refine.sh <issue-number> <owner-login> <file> [comment-id] [label]"
issue="${1:?$usage}"; owner="${2:?$usage}"; file="${3:?$usage}"; comment="${4:-}"; label="${5:-}"
script_dir="$(cd "$(dirname "$0")" && pwd)"
outputs="${GITHUB_OUTPUT:-/dev/null}"

# skip exits 0: the workflow runs no later step and ends green.
skip() { echo "start=false" >> "$outputs"; echo "not started: $1"; exit 0; }
die() { echo "start=false" >> "$outputs"; echo "$1" >&2; exit 1; }

# Each goes into a call or a filter, so anything that is not a number or a login fails here.
[[ "$issue" =~ ^[0-9]+$ ]] || die "\"$issue\" is not an issue number."
[[ "$owner" =~ ^[A-Za-z0-9-]+$ ]] || die "\"$owner\" is not a GitHub login."
[[ "$comment" =~ ^[0-9]*$ ]] || die "\"$comment\" is not a comment's id."

idea=$(gh api "repos/{owner}/{repo}/issues/$issue") \
  || die "Could not read issue #$issue from GitHub, so whether it is an idea is not known."
jq -e 'has("pull_request") | not' <<<"$idea" >/dev/null || skip "#$issue is a pull request"
[ "$(jq -r .state <<<"$idea")" = open ] || skip "issue #$issue is closed"
jq -e 'any(.labels[]; .name == "idea")' <<<"$idea" >/dev/null || skip "issue #$issue is not labelled idea"

# An idea is its author's to edit, so Peta reads one only a trusted account opened; skip posts nothing on it.
author=$(jq -r '.user.login // ""' <<<"$idea")
trusted=0
"$script_dir/trusted.sh" "$author" || trusted=$?
[ "$trusted" -ne 1 ] || skip "issue #$issue was opened by ${author:-an account GitHub no longer names}, and Peta runs only for an idea opened by an account that may write to this repository"
[ "$trusted" -eq 0 ] || die "Whether $author, who opened issue #$issue, may write to this repository is not known, so Peta did not run."

# Peta acts on nobody's comment but the owner's, so nobody else can steer her, and on none that asks the mention agent.
# In lower case, because GitHub's `contains`, which starts the mention agent, ignores case.
if [ -n "$comment" ]; then
  started_by=$(gh api "repos/{owner}/{repo}/issues/comments/$comment") \
    || die "Could not read comment $comment from GitHub, so whether the owner wrote it is not known."
  author=$(jq -r .user.login <<<"$started_by")
  [ "$author" = "$owner" ] || skip "the comment is by $author, and only one by $owner, the repo's owner, starts Peta"
  jq -e '(.body // "") | ascii_downcase | contains("@claude") | not' <<<"$started_by" >/dev/null \
    || skip "the comment holds @claude, which the mention agent answers"
fi

# The owner's "go" is the label the idea carries, by the event that last added it, whatever started the run.
go=false
if jq -e 'any(.labels[]; .name == "ready")' <<<"$idea" >/dev/null; then
  added_by=$(gh api "repos/{owner}/{repo}/issues/$issue/events?per_page=100" --paginate \
      --jq '.[] | select(.event == "labeled" and .label.name == "ready") | .actor.login // ""') \
    || die "Could not read the events of issue #$issue from GitHub, so whether the owner added its ready label is not known."
  added_by=$(tail -n 1 <<<"$added_by")
  [ "$added_by" != "$owner" ] || go=true
  [ "$go" = true ] || [ "$label" != ready ] \
    || skip "the ready label was added by ${added_by:-nobody GitHub names}, and only $owner, the repo's owner, starts Peta with it"
elif [ "$label" = ready ]; then
  skip "the ready label that started this run is no longer on issue #$issue"
fi

# Peta does not run while the Claude usage limit is reached: usage-limit.sh reruns this run.
limit=$("$script_dir/usage-limit.sh" wait "$issue" "Peta's run on this idea") \
  || die "Whether the Claude usage limit is reached is not known, so Peta did not run for issue #$issue."
[ -z "$limit" ] || skip "$limit"

# Her own comments, and each `Filed #<n>` file-slice.sh writes in her session, are the Claude app's.
# Anyone else's is left out, so she cannot act on it, as is the owner's that holds @claude: both agents once ran for
# one, and Peta took the mention agent's reply, which github-actions[bot] posts, for her own (#372).
comments=$(gh api "repos/{owner}/{repo}/issues/$issue/comments?per_page=100" --paginate \
    --jq ".[] | select((.user.login == \"$owner\" and ((.body // \"\") | ascii_downcase | contains(\"@claude\") | not))
        or (.user.login == \"claude[bot]\" and .user.type == \"Bot\"))
      | {login: .user.login, at: .created_at, body: (.body // \"\")} | @json") \
  || die "Could not read the comments on issue #$issue from GitHub, so what the owner answered is not known."

if [ "$go" = true ]; then
  # A proposal is a comment of Peta's with the heading propose.sh asks of one; the owner's that quotes it is none.
  if ! jq -es 'any(.[]; .login == "claude[bot]" and (.body | test("(^|\n)## Tickets\r?(\n|$)")))' <<<"$comments" >/dev/null; then
    # The first line says what a person must do.
    gh issue comment "$issue" --body "Add the \`ready\` label again once Peta's proposal is on this idea, and she files its tickets.

The label accepted nothing, because this idea holds no proposal yet. It was taken off." >/dev/null \
      && gh issue edit "$issue" --remove-label ready >/dev/null \
      || die "The ready label on issue #$issue accepts nothing, because the idea holds no proposal yet, but the idea could not be notified and the label taken off."
    [ "$label" != ready ] || skip "issue #$issue holds no proposal of Peta's for the ready label to accept: it was notified"
    go=false
  else
    # The label is the owner's word once, so it comes off and a later proposal can be given it again.
    gh issue edit "$issue" --remove-label ready >/dev/null \
      || die "The ready label could not be taken off issue #$issue, so Peta did not run. Take it off and add it again."
    # A failed comment does not stop Peta: the label is off already, so stopping would lose the owner's go.
    gh issue comment "$issue" --body "Peta's proposal is accepted, and she is filing its tickets." >/dev/null \
      || echo "Could not say on issue #$issue that its proposal is accepted. Peta runs anyway." >&2
  fi
fi

# Peta reads the product's usage as the latest weekly page shows the owner, which usage.sh wrote under this heading.
weekly=""
if page=$(gh api "repos/{owner}/{repo}/contents/metrics.md?ref=sessions" -H "Accept: application/vnd.github.raw" 2>&1); then
  weekly=$(awk '/^## / { inside = ($0 == "## Usage by week") } inside' <<<"$page")
# A 404 means no page yet, so no usage to read.
elif [[ "$page" != *"HTTP 404"* ]]; then
  die "Could not read metrics.md on the sessions branch from GitHub, so the product's usage by week is not known and Peta did not run."
fi

# Written in one go, once everything is read: a failed read leaves no file.
mkdir -p "$(dirname "$file")"
{
  jq -r '"# Idea #\(.number): \(.title)\n\n\(.body // "")\n"' <<<"$idea"
  [ -z "$weekly" ] || printf "===== the product's usage, from metrics.md on the sessions branch =====\n%s\n\n" "$weekly"
  [ -z "$comments" ] || jq -r '"===== comment by \(.login), \(.at) =====\n\(.body)\n"' <<<"$comments"
  [ "$go" != true ] || printf '===== the `ready` label, added by %s =====\ngo\n' "$owner"
} > "$file"
# Its agents run on the second model while the first's limit holds it; a run whose model cannot be read starts on the first.
"$script_dir/usage-limit.sh" start "$issue" "Peta's run on this idea" >&2 || echo "#$issue: Peta's run on this idea runs on the first model." >&2
echo "start=true" >> "$outputs"
echo "started: the idea and $(grep -c '^===== comment by ' "$file" || true) comments are in $file"
