#!/usr/bin/env bash
# Tests for cut-rule-files.sh, which files the ticket that cuts a rule file over its word budget.
. "$(dirname "$0")/helpers.sh"

main_holds() {
  mkdir -p "$T/main/repo/.tinyfactory" "$(dirname "$T/main/repo/$3")"
  echo "$1 $3" >> "$T/main/repo/.tinyfactory/rule-files.txt"
  # shellcheck disable=SC2046
  echo $(seq "$2") > "$T/main/repo/$3"
}
# a_ticket <number> <state> <opened at> <title> [pull]: one GitHub lists among the open tickets, or those changed this month.
# The state `duplicate` is one closed as a duplicate. Each is filed by the workflows' own token.
a_ticket() {
  jq -cn --argjson n "$1" --arg state "$2" --arg at "$3" --arg title "$4" --arg pull "${5:-}" \
    '{number: $n, state: $state, state_reason: null, created_at: $at, title: $title, labels: [{name: "factory"}],
      user: {login: "github-actions[bot]", type: "Bot"}}
     | if $state == "duplicate" then .state = "closed" | .state_reason = "duplicate" else . end
     | if $pull != "" then .pull_request = {} else . end' >> "$T/tickets"
}
export -f a_ticket
# The month is November 2026, and the next ticket filed is #30. $T/title-<n> and $T/body-<n> hold what was filed.
# GitHub lists a filed ticket before any with a larger number, and so does this. With $T/together, no run is told the open
# tickets before two runs have asked for them, and none files a ticket before both were told.
github() {
  : > "$T/fail"; : > "$T/tickets"
  stub date 'echo 2026-11'
  stub gh '
    while IFS= read -r words; do
      case "$*" in "$words"*) echo "gh: failed: $*" >&2; exit 1 ;; esac
    done < "$T/fail"
    wait_for() { for _ in $(seq 400); do [ "$(grep -cF -- "$2" "$3" 2>/dev/null)" -lt "$1" ] || return 0; sleep 0.05; done; }
    case "$*" in
      "api repos/{owner}/{repo}/tarball/main") tar -cz -C "$T/main" repo ;;
      "api repos/{owner}/{repo}/issues?state=open&labels=factory&per_page=100 --paginate --jq "*)
        [ ! -e "$T/together" ] || wait_for 2 "issues?state=open&labels=factory" "$T/calls"
        json "$(jq -sc "map(select(.state == \"open\"))" "$T/tickets")" "$@"
        echo told >> "$T/told" ;;
      "api --method GET repos/{owner}/{repo}/issues -f state=all -f labels=factory -f since=2026-11-01T00:00:00Z -f per_page=100 --paginate --jq "*)
        json "$(jq -sc . "$T/tickets")" "$@" ;;
      "issue create --title "*)
        [ ! -e "$T/together" ] || wait_for 2 told "$T/told"
        # In the order each call was appended, which no two share: a call lists its ticket once the one before has.
        echo "$$" >> "$T/order"
        place=$(grep -nxF "$$" "$T/order" | cut -d: -f1); n=$((29 + place)); echo "$n" > "$T/filed"
        [ "$place" -eq 1 ] || wait_for 1 "$((n - 1))" "$T/listed"
        printf "%s" "$4" > "$T/title-$n"; printf "%s\n" "${@: -1}" > "$T/body-$n"
        a_ticket "$n" open "2026-11-21T22:00:00Z" "$4"
        echo "$n" >> "$T/listed"
        echo "https://github.com/owner/myapp/issues/$n" ;;
      "api repos/{owner}/{repo}/issues?state=open&sort=created&direction=desc&per_page=100")
        jq -sc "map(select(.state == \"open\")) | reverse" "$T/tickets" ;;
      "issue edit "*" --remove-label ready") ;;
      "api --method GET repos/{owner}/{repo}/issues -f state=open -f labels=factory -f per_page=100 --paginate --jq "*)
        json "$(jq -sc "map(select(.state == \"open\"))" "$T/tickets")" "$@" ;;
      "issue close "*" --reason completed --comment "*)
        jq -c "if .number == $3 then .state = \"closed\" | .state_reason = \"completed\" else . end" "$T/tickets" > "$T/tickets.new"
        mv "$T/tickets.new" "$T/tickets" ;;
      "issue close "*" --reason duplicate --comment "*)
        jq -c "if .number == $3 then .state = \"closed\" | .state_reason = \"duplicate\" else . end" "$T/tickets" > "$T/tickets.new"
        mv "$T/tickets.new" "$T/tickets" ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
}
cut() { run "$scripts/cut-rule-files.sh" "$@"; }
expect_buildable() {
  local problems
  problems=$("$scripts/check-ticket.sh" --draft factory "$(cat "$T/title-$1")" "$T/body-$1") \
    || fail "expected check-ticket.sh to pass the ticket filed as #$1: $problems"
}
expect_nothing_left() {
  [ -z "$(ls -A "$T/tmp")" ] || fail "expected nothing left in the temporary folder, found: $(ls -A "$T/tmp")"
}

scenario "a file an eighth over its budget on main: one ticket is filed with ready, and says to move or delete and not to raise the budget"
github
main_holds 800 900 TASTE.md
main_holds 600 600 DESIGN.md
cut
expect_status 0
expect_calls 1 "gh issue create"
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready --body ## Change'
expect_call '`TASTE.md` holds 900 words on `main`, and its budget in `.tinyfactory/rule-files.txt` is 800 words.'
expect_call 'move what only some tasks need to the document those tasks read, and delete what no agent needs to do its work well, to avoid a mistake or to save tokens (`.claude/skills/write/SKILL.md`, pattern 1). Do not raise the budget.'
expect_output "TASTE.md holds 900 words and its budget is 800: filed with ready, and its build starts when a slot is free, https://github.com/owner/myapp/issues/30"
expect_buildable 30
expect_nothing_left

scenario "a file a twentieth over its budget and one a tenth over exactly: no ticket is filed, and tickets are listed only to close one"
github
main_holds 800 840 TASTE.md
main_holds 800 880 DESIGN.md
cut
expect_status 0
expect_output "TASTE.md holds 840 words and its budget is 800, a tenth over or less, so no ticket was filed"
expect_output "DESIGN.md holds 880 words and its budget is 800, a tenth over or less, so no ticket was filed"
expect_calls 1 "gh api --method GET repos/{owner}/{repo}/issues -f state=open "
expect_calls 2 "gh "
expect_nothing_left

scenario "a file a twentieth over its budget beside one an eighth over: only the file an eighth over gets a ticket"
github
main_holds 800 840 TASTE.md
main_holds 800 900 DESIGN.md
cut
expect_status 0
expect_calls 1 "gh issue create"
expect_call 'gh issue create --title Cut `DESIGN.md` to budget --label factory --label ready '
expect_output "TASTE.md holds 840 words and its budget is 800, a tenth over or less, so no ticket was filed"

scenario "the same file is over while its ticket is open: no second ticket is filed"
github
main_holds 800 900 TASTE.md
a_ticket 21 open "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
cut
expect_status 0
expect_no_call "gh issue create"
expect_output "TASTE.md holds 900 words and its budget is 800; issue #21 is open to cut it, so no second ticket was filed"

scenario "an open ticket titled as the one for the file that a stranger opened stops nothing: the ticket is filed"
github
main_holds 800 900 TASTE.md
a_ticket 21 open "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
jq -c '.user = {login: "stranger", type: "User"} | .author_association = "NONE"' "$T/tickets" > "$T/tickets.new" && mv "$T/tickets.new" "$T/tickets"
cut
expect_status 0
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready'
expect_no_output "issue #21 is open"

scenario "two runs started together for one file over its budget: one ticket is left open, and the later is closed as a duplicate"
github
main_holds 800 900 TASTE.md
touch "$T/together"
"$scripts/cut-rule-files.sh" > "$T/other" 2>&1 &
cut
wait
expect_status 0
expect_calls 2 "gh issue create"
[ "$(jq -sc 'map(select(.state == "open") | .number)' "$T/tickets")" = "[30]" ] \
  || fail "expected #30 alone to be left open, got: $(jq -sc 'map(select(.state == "open") | .number)' "$T/tickets")"
expect_calls 1 "gh issue close 31 --reason duplicate --comment Nothing to do: two runs filed this ticket at once, and #30, filed first, is the one that is built."
out+=$'\n'$(cat "$T/other")
expect_output "TASTE.md holds 900 words and its budget is 800: filed with ready, and its build starts when a slot is free, https://github.com/owner/myapp/issues/30"
expect_output "TASTE.md holds 900 words and its budget is 800; another run filed issue #30 to cut it at the same time, so https://github.com/owner/myapp/issues/31 was closed"

scenario "a ticket closed as a duplicate counts for no proposal: the third ticket in a month after one is filed with ready"
github
main_holds 800 900 TASTE.md
a_ticket 21 closed "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 duplicate "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
cut
expect_status 0
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready '
expect_no_call "--label proposal"

scenario "the ticket is filed, and whether another run filed it too cannot be read: it says so, and the ticket stays open"
github
main_holds 800 900 TASTE.md
echo "api repos/{owner}/{repo}/issues?state=open&sort=created" > "$T/fail"
cut
expect_status 0
expect_output "Whether another run filed the same ticket as #30 could not be read from GitHub, so #30 stays open."
expect_output "filed with ready, and its build starts when a slot is free, https://github.com/owner/myapp/issues/30"
expect_no_call "gh issue close"

scenario "an open ticket for another file, a closed one for this file and a pull request titled as the ticket stop nothing"
github
main_holds 800 900 TASTE.md
a_ticket 21 open "2026-11-02T09:00:00Z" 'Cut `DESIGN.md` to budget'
a_ticket 22 closed "2026-11-03T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 23 open "2026-11-04T09:00:00Z" 'Cut `TASTE.md` to budget' pull
cut
expect_status 0
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready '

scenario "each file over its budget gets its own ticket, and one in budget gets none"
github
main_holds 800 900 TASTE.md
main_holds 600 600 DESIGN.md
main_holds 800 900 .claude/skills/implement/SKILL.md
cut
expect_status 0
expect_calls 2 "gh issue create"
expect_call 'gh issue create --title Cut `TASTE.md` to budget '
expect_call 'gh issue create --title Cut `.claude/skills/implement/SKILL.md` to budget '
expect_no_call 'DESIGN.md'

scenario "the third ticket for one file in a calendar month is a proposal that names the two choices, and gets no ready"
github
main_holds 800 900 TASTE.md
a_ticket 21 closed "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 closed "2026-11-09T09:00:00Z" 'Cut `TASTE.md` to budget'
cut
expect_status 0
expect_calls 1 "gh issue create"
expect_first_line 'gh issue create --title Cut `TASTE.md` to budget --label factory --label proposal --body' 'Choose one of the two below and edit "Change" to say which, then add the `ready` label: nothing is built until then.'
expect_call "Two tickets opened in 2026-11 already cut it."
expect_call "- a larger budget, with its decision row;"
expect_call "- a split of the file, so that what only some tasks need is in a document those tasks read."
expect_no_call "--label ready"
expect_output "TASTE.md holds 900 words and its budget is 800, for the third time in 2026-11: a proposal waits for the owner, https://github.com/owner/myapp/issues/30"
expect_buildable 30

scenario "two tickets titled as the file's that strangers opened this month make no proposal: the ticket is filed with ready"
github
main_holds 800 900 TASTE.md
a_ticket 21 closed "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 closed "2026-11-09T09:00:00Z" 'Cut `TASTE.md` to budget'
jq -c '.user = {login: "stranger", type: "User"} | .author_association = "NONE"' "$T/tickets" > "$T/tickets.new" && mv "$T/tickets.new" "$T/tickets"
cut
expect_status 0
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready '
expect_no_call "--label proposal"

scenario "the second ticket in a month, after two in the month before and two for another file, is no proposal"
github
main_holds 800 900 TASTE.md
a_ticket 19 closed "2026-10-20T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 20 closed "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 21 closed "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 closed "2026-11-03T09:00:00Z" 'Cut `DESIGN.md` to budget'
a_ticket 23 closed "2026-11-04T09:00:00Z" 'Cut `DESIGN.md` to budget'
cut
expect_status 0
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready '
expect_no_call "--label proposal"

scenario "no file over its budget: nothing is filed, and tickets are listed only to close one"
github
main_holds 700 700 TASTE.md
cut
expect_status 0
expect_output "no rule file on main is over its word budget"
expect_calls 1 "gh api --method GET repos/{owner}/{repo}/issues -f state=open "
expect_calls 2 "gh "
expect_nothing_left

scenario "a ticket open to cut a file that main now holds within its budget: it is closed as completed, with the words and the budget"
github
main_holds 800 790 TASTE.md
main_holds 600 600 DESIGN.md
a_ticket 21 open "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 open "2026-11-02T09:00:00Z" 'Cut `DESIGN.md` to budget'
cut
expect_status 0
expect_call 'gh issue close 21 --reason completed --comment `TASTE.md` holds 790 words on `main`, and its budget in `.tinyfactory/rule-files.txt` is 800 words, so nothing is left to cut.'
expect_call 'gh issue close 22 --reason completed --comment `DESIGN.md` holds 600 words on `main`, and its budget in `.tinyfactory/rule-files.txt` is 600 words, so nothing is left to cut.'
expect_output "TASTE.md holds 790 words and its budget is 800: issue #21 was closed, as nothing is left to cut"
expect_no_call "gh issue create"

scenario "a ticket open to cut a file still over its budget, if only a twentieth, stays open, and a stranger's for a file within it too"
github
main_holds 800 840 TASTE.md
main_holds 600 500 DESIGN.md
a_ticket 21 open "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 open "2026-11-02T09:00:00Z" 'Cut `DESIGN.md` to budget'
jq -c 'if .number == 22 then .user = {login: "stranger", type: "User"} | .author_association = "NONE" else . end' "$T/tickets" > "$T/tickets.new" && mv "$T/tickets.new" "$T/tickets"
cut
expect_status 0
expect_no_call "gh issue close"

scenario "a ticket open to cut a file within its budget stays open while it is in progress, or when main has no budget line for its file"
github
main_holds 800 790 TASTE.md
a_ticket 21 open "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 open "2026-11-02T09:00:00Z" 'Cut `OLD.md` to budget'
jq -c 'if .number == 21 then .labels += [{name: "in-progress"}] else . end' "$T/tickets" > "$T/tickets.new" && mv "$T/tickets.new" "$T/tickets"
echo "an old rule file" > "$T/main/repo/OLD.md"
cut
expect_status 0
expect_no_call "gh issue close"

scenario "a close that GitHub refuses is said on stderr, and the ticket due for another file is still filed"
github
main_holds 800 790 TASTE.md
main_holds 600 700 DESIGN.md
a_ticket 21 open "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
echo "issue close 21" > "$T/fail"
status=0
out=$("$scripts/cut-rule-files.sh" 2> "$T/stderr") || status=$?
expect_status 0
grep -qF "Could not close issue #21, though TASTE.md holds 790 words and its budget is 800; the next merge tries again." "$T/stderr" \
  || fail "expected stderr to say issue #21 could not be closed, got: $(cat "$T/stderr")"
expect_call 'gh issue create --title Cut `DESIGN.md` to budget --label factory --label ready '
expect_output "DESIGN.md holds 700 words and its budget is 600: filed with ready"

scenario "the open tickets cannot be listed to close one: it is said on stderr, and the ticket due is still filed"
github
main_holds 800 900 TASTE.md
echo "api --method GET repos/{owner}/{repo}/issues -f state=open" > "$T/fail"
cut
expect_status 0
expect_output "Could not list the open tickets that cut a rule file, so none was closed; the next merge tries again."
expect_call 'gh issue create --title Cut `TASTE.md` to budget --label factory --label ready '

for words in "api repos/{owner}/{repo}/tarball/main" "api repos/{owner}/{repo}/issues?state=open" "api --method GET repos/{owner}/{repo}/issues -f state=all"; do
  scenario "stops with a message, having filed nothing, when GitHub fails: gh $words"
  github
  main_holds 800 900 TASTE.md
  echo "$words" > "$T/fail"
  cut
  expect_status 1
  expect_output "no ticket was filed"
  expect_no_call "gh issue create"
  expect_nothing_left
done

scenario "stops with a message when the ticket cannot be filed"
github
main_holds 800 900 TASTE.md
echo "issue create" > "$T/fail"
cut
expect_status 1
expect_output "Could not file the ticket that cuts TASTE.md to its word budget; the next merge files it."
expect_nothing_left

scenario "stops with a message when the proposal cannot be filed"
github
main_holds 800 900 TASTE.md
a_ticket 21 closed "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 closed "2026-11-09T09:00:00Z" 'Cut `TASTE.md` to budget'
echo "issue create" > "$T/fail"
cut
expect_status 1
expect_output "Could not file the proposal for TASTE.md, over its word budget for the third time in 2026-11; the next merge files it."

scenario "stops with a message, having filed nothing, when the list on main names a file main does not hold"
github
main_holds 800 900 TASTE.md
echo "1100 .tinyfactory/README.md" >> "$T/main/repo/.tinyfactory/rule-files.txt"
cut
expect_status 1
expect_output "The list of rule files on main could not be read, so no ticket was filed: "
expect_output ".tinyfactory/rule-files.txt:2: .tinyfactory/README.md is not a file"
expect_no_call "gh issue create"

scenario "count prints how many such tickets each file had in the month, whatever their state but closed as a duplicate"
github
a_ticket 19 closed "2026-10-30T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 21 closed "2026-11-02T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 22 open "2026-11-09T09:00:00Z" 'Cut `TASTE.md` to budget'
a_ticket 23 closed "2026-11-10T09:00:00Z" 'Cut `.claude/skills/retro/SKILL.md` to budget'
a_ticket 24 closed "2026-11-11T09:00:00Z" 'Cut the cost of a retro'
a_ticket 25 open "2026-11-12T09:00:00Z" 'Cut `DESIGN.md` to budget' pull
a_ticket 26 duplicate "2026-11-09T09:00:00Z" 'Cut `TASTE.md` to budget'
cut count 2026-11
expect_status 0
[ "$out" = "1 .claude/skills/retro/SKILL.md"$'\n'"2 TASTE.md" ] || fail "expected one ticket for the retro skill and two for TASTE.md, the duplicate not counted, and nothing else"

scenario "count prints nothing for a month with no such ticket"
github
a_ticket 24 closed "2026-11-11T09:00:00Z" 'Cut the cost of a retro'
cut count 2026-11
expect_status 0
[ -z "$out" ] || fail "expected no output"

scenario "count stops with a message when GitHub fails"
github
echo "api --method GET" > "$T/fail"
cut count 2026-11
expect_status 1
expect_output "Could not list the tickets opened in 2026-11, so the tickets that cut a rule file are not counted."

for words in "count" "count 2026-13" "count 2026-W47" "--month 2026-11"; do
  scenario "rejects, and calls nothing: cut-rule-files.sh $words"
  github
  # shellcheck disable=SC2086
  cut $words
  expect_status 1
  expect_output "Usage: cut-rule-files.sh"
  expect_no_call "gh "
done

scenario "the gate passes the ticket for each of the factory's own rule files, the one with the longest path included"
github
while read -r budget file; do
  case "$budget" in '' | '#'*) continue ;; esac
  main_holds 1 2 "$file"
done < "$root/.tinyfactory/rule-files.txt"
cut
expect_status 0
for title in "$T"/title-*; do
  expect_buildable "${title##*-}"
done
[ "$(cat "$T/filed")" -gt 30 ] || fail "expected a ticket for each rule file"
