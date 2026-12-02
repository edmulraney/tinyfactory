#!/usr/bin/env bash
# Records an ended conversation with the operator on the `sessions` branch: its transcript, and a line of its figures.
# Usage: record-conversation.sh <issue-number>   (by record-conversation.yml, when a conversation's issue closes)
#        The line goes in conversations.jsonl, which the factory console's Cost and time reads.
#        Reads only the comments of the account that opened the conversation, which the console wrote. Recording one
#        again replaces its line. Needs GH_TOKEN (issues: read; contents: write) and GITHUB_REPOSITORY. A failed call to
#        GitHub exits 1 with a message, and nothing is recorded.
set -euo pipefail

usage="Usage: record-conversation.sh <issue-number>"
number="${1:?$usage}"
die() { echo "$1" >&2; exit 1; }
[[ "$number" =~ ^[0-9]+$ ]] || die "\"$number\" is not an issue number. $usage"

issue=$(gh api "repos/{owner}/{repo}/issues/$number") \
  || die "Could not read issue #$number from GitHub, so its conversation is not recorded."
if ! jq -e 'any(.labels[]; .name == "console")' <<<"$issue" >/dev/null; then
  echo "issue #$number is no conversation with the operator: nothing was recorded"
  exit 0
fi
author=$(jq -r '.user.login // ""' <<<"$issue")
comments=$(gh api "repos/{owner}/{repo}/issues/$number/comments?per_page=100" --paginate \
    --jq ".[] | select(.user.login == \"$author\") | {at: .created_at, body: (.body // \"\")}") \
  || die "Could not read the comments on issue #$number from GitHub, so its conversation is not recorded."

# Each message, as the console wrote it: the owner's, or the operator's reply with the figures the Claude API gave for it.
transcript=$(jq -s '
  map(if (.body | startswith("<!-- console: reply ")) then
        (.body | capture("^<!-- console: reply (?<record>\\{.*?\\}) -->\\n\\n?(?<text>[\\s\\S]*)$")) as $reply
        | {from: "operator", at, text: $reply.text} + ($reply.record | fromjson)
      else {from: "owner", at, text: (.body | sub("^<!-- console: message -->\\n\\n?"; ""))} end)' <<<"$comments") \
  || die "A comment on issue #$number could not be read as the console writes one, so its conversation is not recorded."
line=$(jq -c --argjson issue "$issue" '
  map(select(.from == "operator")) as $replies
  | def total(field): $replies | map(.[field] // 0) | add // 0;
  {conversation: $issue.number, opened_at: $issue.created_at, closed_at: $issue.closed_at,
   messages: (map(select(.from == "owner")) | length), requests: total("requests"),
   input_tokens: total("input_tokens"), output_tokens: total("output_tokens"),
   cache_read_input_tokens: total("cache_read_input_tokens"), cache_creation_input_tokens: total("cache_creation_input_tokens"),
   context_tokens: ($replies | map(.context_tokens // 0) | max // 0), models: ($replies | map(.models // []) | add // [] | unique)}' <<<"$transcript")

. "$(dirname "$0")/sessions-branch.sh"
name="$(date -u +%Y%m%dT%H%M%SZ)-operator-run${GITHUB_RUN_ID:-local}.json"

# add_conversation <clone>: what push_to_sessions runs in each fresh clone of the branch.
add_conversation() {
  local file="$1/conversations.jsonl"
  mkdir -p "$1/conversation-$number" && printf '%s\n' "$transcript" > "$1/conversation-$number/$name" || return 1
  if [ -f "$file" ]; then
    jq -c --argjson n "$number" 'select(.conversation != $n)' "$file" > "$file.kept" && mv "$file.kept" "$file" || return 1
  fi
  printf '%s\n' "$line" >> "$file"
}
push_to_sessions "conversation: #$number" add_conversation \
  || die "The conversation of issue #$number could not be written to the sessions branch, so it is not recorded."
echo "recorded the conversation of issue #$number on the sessions branch: conversation-$number/$name and its line in conversations.jsonl"
