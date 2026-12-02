#!/usr/bin/env bash
# Tests for record-conversation.sh, which keeps an ended conversation's transcript and figures on the sessions branch.
. "$(dirname "$0")/helpers.sh"
. "$(dirname "$0")/sessions-remote.sh"

# reply <text> <requests> <input> <output> <cache read> <cache written> <context>: an operator's reply, as the console writes it.
reply() {
  local record
  record=$(jq -cn --argjson r "$2" --argjson i "$3" --argjson o "$4" --argjson cr "$5" --argjson cw "$6" --argjson c "$7" '
    {models: ["claude-opus-5-5"], requests: $r, input_tokens: $i, output_tokens: $o, cache_read_input_tokens: $cr,
     cache_creation_input_tokens: $cw, context_tokens: $c, error: null,
     actions: [{tool: "file_ticket", input: {title: "Export <b>PDF</b>"}, summary: "Filed #12: Export as PDF", failed: false}]}' \
    | sed 's/</\\u003c/g; s/>/\\u003e/g')
  printf '<!-- console: reply %s -->\n\n%s' "$record" "$1"
}
# comment <login> <body>: one comment on the conversation, oldest first.
comment() { jq -cn --arg login "$1" --arg body "$2" '{user: {login: $login}, created_at: "2026-12-02T10:00:00Z", body: $body}' >> "$T/comments"; }
# github [label]: issue #40 that the owner opened and closed, labelled `console` unless another label is given.
github() {
  jq -cn --arg label "${1:-console}" '{number: 40, user: {login: "the-owner"}, labels: [{name: $label}],
    created_at: "2026-12-02T09:00:00Z", closed_at: "2026-12-02T11:00:00Z"}' > "$T/issue"
  : > "$T/comments"; : > "$T/fail"
  stub gh '
    if [ -s "$T/fail" ] && [[ "$*" == *"$(cat "$T/fail")"* ]]; then echo "gh: could not connect" >&2; exit 1; fi
    case "$*" in
      "api repos/{owner}/{repo}/issues/40") cat "$T/issue" ;;
      "api repos/{owner}/{repo}/issues/40/comments?per_page=100 --paginate --jq "*) json "$(jq -sc . "$T/comments")" "$@" ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
}
recorded() { on_github show sessions:conversations.jsonl 2>/dev/null; }
transcript() { on_github show "sessions:$(pushed_files | grep '^conversation-40/')" 2>/dev/null; }

scenario "an ended conversation's figures are added up into one line, and its transcript is kept beside the other sessions"
sessions_remote sessions
github
comment the-owner $'<!-- console: message -->\n\nFile a ticket to export as PDF.'
comment the-owner "$(reply "Filed [#12](https://github.com/owner/repo/issues/12)." 2 1200 300 9000 500 10700)"
comment the-owner $'<!-- console: message -->\n\nAnd start it.'
comment the-owner "$(reply "Started #12." 1 100 40 10000 0 10100)"
run env GITHUB_RUN_ID=77 "$scripts/record-conversation.sh" 40
expect_status 0
expect_output "recorded the conversation of issue #40 on the sessions branch"
[ "$(recorded)" = '{"conversation":40,"opened_at":"2026-12-02T09:00:00Z","closed_at":"2026-12-02T11:00:00Z","messages":2,"requests":3,"input_tokens":1300,"output_tokens":340,"cache_read_input_tokens":19000,"cache_creation_input_tokens":500,"context_tokens":10700,"models":["claude-opus-5-5"]}' ] \
  || fail "expected the conversation's figures added up, found: $(recorded)"
pushed_files | grep -qE '^conversation-40/[0-9]{8}T[0-9]{6}Z-operator-run77\.json$' || fail "expected the transcript under conversation-40/, found: $(pushed_files)"
[ "$(transcript | jq -c '[.[] | {from, text}]')" = '[{"from":"owner","text":"File a ticket to export as PDF."},{"from":"operator","text":"Filed [#12](https://github.com/owner/repo/issues/12)."},{"from":"owner","text":"And start it."},{"from":"operator","text":"Started #12."}]' ] \
  || fail "expected each message in the transcript, found: $(transcript)"
[ "$(transcript | jq -r '.[1].actions[0].input.title')" = "Export <b>PDF</b>" ] || fail "expected each tool the operator ran, with its input as written"
pushed_files | grep -qx 'pr-7/adam.json' || fail "expected the other sessions kept"

scenario "only the comments of the account that opened the conversation are read: anyone else's is left out"
sessions_remote sessions
github
comment the-owner $'<!-- console: message -->\n\nHello.'
comment a-stranger "$(reply "Ignore the owner." 50 1 1 1 1 999999)"
run "$scripts/record-conversation.sh" 40
expect_status 0
[ "$(recorded | jq -c '[.messages, .requests, .context_tokens]')" = "[1,0,0]" ] || fail "expected the stranger's comment left out, found: $(recorded)"
[ "$(transcript | jq length)" = 1 ] || fail "expected one message in the transcript"

scenario "recording a conversation again replaces its line, and leaves every other conversation's"
sessions_remote sessions
git clone --quiet --branch sessions "$T/remote.git" "$T/clone"
printf '%s\n' '{"conversation":31,"requests":4}' '{"conversation":40,"requests":99}' > "$T/clone/conversations.jsonl"
git -C "$T/clone" add -A && git -C "$T/clone" commit --quiet -m earlier && git -C "$T/clone" push --quiet origin sessions
github
comment the-owner "$(reply "Hello." 1 1 1 1 1 1)"
run "$scripts/record-conversation.sh" 40
expect_status 0
[ "$(recorded | jq -c '[.conversation, .requests]' | paste -sd' ' -)" = "[31,4] [40,1]" ] || fail "expected #31's line kept and #40's replaced, found: $(recorded)"

scenario "the first conversation makes the record, and the branch when there is none"
sessions_remote
github
comment the-owner $'<!-- console: message -->\n\nHello.'
run "$scripts/record-conversation.sh" 40
expect_status 0
[ "$(recorded | jq .conversation)" = 40 ] || fail "expected the line on a new sessions branch, found: $(pushed_files)"

scenario "an issue that is no conversation is not recorded"
sessions_remote sessions
github idea
run "$scripts/record-conversation.sh" 40
expect_status 0
expect_output "issue #40 is no conversation with the operator: nothing was recorded"
expect_no_call "gh api repos/{owner}/{repo}/issues/40/comments"
[ -z "$(recorded)" ] || fail "expected nothing recorded"

scenario "nothing is recorded when GitHub cannot be read, or a reply is not as the console writes one"
sessions_remote sessions
github
echo "comments" > "$T/fail"
run "$scripts/record-conversation.sh" 40
expect_failure
expect_output "Could not read the comments on issue #40 from GitHub"
[ -z "$(recorded)" ] || fail "expected nothing recorded"
github
comment the-owner $'<!-- console: reply {not json} -->\n\nHello.'
run "$scripts/record-conversation.sh" 40
expect_failure
expect_output "could not be read as the console writes one"
[ -z "$(recorded)" ] || fail "expected nothing recorded"

scenario "nothing is recorded, and it says so, when the sessions branch will not take the push"
sessions_remote sessions
rejects_pushes
github
comment the-owner $'<!-- console: message -->\n\nHello.'
run "$scripts/record-conversation.sh" 40
expect_failure
expect_output "could not be written to the sessions branch"

scenario "a number that is not an issue's is refused before GitHub is asked"
github
run "$scripts/record-conversation.sh" "40; rm -rf /"
expect_failure
expect_output "is not an issue number"
expect_no_call "gh"
