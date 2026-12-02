#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/in-progress.sh: the tickets in progress, one per line.
. "$(dirname "$0")/helpers.sh"

# $T/issues and $T/pulls hold what gh prints, and $T/ready the open issues labelled ready; $T/fail holds the start
# of each call that should fail.
github() {
  echo '[]' > "$T/issues"
  echo '[]' > "$T/ready"
  echo '[]' > "$T/pulls"
  : > "$T/fail"
  stub gh '
    while read -r pattern; do
      case "$*" in "$pattern"*) echo "gh: could not connect" >&2; exit 1 ;; esac
    done < "$T/fail"
    case "$*" in
      "api repos/{owner}/{repo}/issues?state=open&labels=in-progress&per_page=100 --paginate --jq "*) json "$(cat "$T/issues")" "$@" ;;
      "api repos/{owner}/{repo}/issues?state=open&labels=ready&per_page=100 --paginate --jq "*) json "$(cat "$T/ready")" "$@" ;;
      "pr list --state open --limit 100 --json number,headRefName,author,labels,isDraft") cat "$T/pulls" ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
}
pull() {
  jq -cn --argjson number "$1" --arg branch "$2" --arg author "${3:-app/claude}" --arg label "${4:-}" \
    --argjson draft "${5:-false}" \
    '{number: $number, headRefName: $branch, author: {login: $author}, isDraft: $draft,
      labels: (if $label == "" then [] else [{name: $label}] end)}'
}
pulls_are() { printf '%s\n' "$@" | jq -cs . > "$T/pulls"; }
expect_lines() {
  [ "$out" = "$1" ] || fail "expected exactly:"$'\n'"$1"
}

full() { run "$scripts/in-progress.sh" full <<<"$(printf '%s\n' "$@")"; }

scenario "with three tickets being built or checked a fourth build may start: it prints nothing, and asks GitHub nothing"
github
full "20 #20 (being built)" "21 #21 (pull request #31)" "24 #24 (being built)"
expect_status 0
expect_lines ""
expect_no_call "gh "

scenario "with four tickets being built or checked a fifth build may start"
github
full "20 #20 (being built)" "21 #21 (pull request #31)" "24 #24 (being built)" "25 #25 (pull request #35)"
expect_status 0
expect_lines ""
expect_no_call "gh "

scenario "with nothing in progress a further build may start"
github
full ""
expect_status 0
expect_lines ""

scenario "five being built or checked are the limit: it says so, what frees a slot, and which five"
github
full "20 #20 (being built, in draft pull request #30)" "21 #21 (pull request #31)" \
  "22 #22 (pull request #32, waiting for a person)" "23 #23 (draft pull request #33, left unfinished)" \
  "24 #24 (being built)" "25 #25 (pull request #35)"
expect_status 0
expect_lines "5 tickets are being built or checked
one of them has merged, been closed or been flagged for a person
20 #20 (being built, in draft pull request #30)
21 #21 (pull request #31)
23 #23 (draft pull request #33, left unfinished)
24 #24 (being built)
25 #25 (pull request #35)"

scenario "the repository variable sets the limit of builds: at three, three being built or checked are the limit"
github
IN_PROGRESS_LIMIT=3 full "20 #20 (being built)" "21 #21 (pull request #31)" "24 #24 (being built)"
expect_status 0
expect_lines "3 tickets are being built or checked
one of them has merged, been closed or been flagged for a person
20 #20 (being built)
21 #21 (pull request #31)
24 #24 (being built)"

scenario "the repository variable sets the limit of builds: at seven, five being built or checked leave a slot"
github
IN_PROGRESS_LIMIT=7 full "20 #20 (being built)" "21 #21 (pull request #31)" "24 #24 (being built)" "25 #25 (pull request #35)" "26 #26 (being built)"
expect_status 0
expect_lines ""

for limit in 0 five; do
  scenario "stops, saying what the variable holds, when IN_PROGRESS_LIMIT is $limit, which is no number of builds"
  github
  IN_PROGRESS_LIMIT=$limit full "20 #20 (being built)"
  expect_failure
  expect_output "IN_PROGRESS_LIMIT holds '$limit'"
done

scenario "a pull request waiting for the owner is not being built: four of them beside four builds leave a slot"
github
full "20 #20 (being built)" "21 #21 (pull request #31)" "26 #26 (being built)" "27 #27 (being built)" "22 #22 (pull request #32, waiting for a person)" \
  "23 #23 (pull request #33, waiting for a person)" "24 #24 (pull request #34, waiting for a person)" \
  "25 #25 (pull request #35, waiting for a person)"
expect_status 0
expect_lines ""

scenario "five pull requests waiting for the owner are the limit: it says so, what frees a slot, and which five"
github
full "20 #20 (being built)" "22 #22 (pull request #32, waiting for a person)" \
  "23 #23 (pull request #33, waiting for a person; pull request #36, waiting for a person)" \
  "24 #24 (pull request #34, waiting for a person)" "25 #25 (pull request #35, waiting for a person)"
expect_status 0
expect_lines "5 pull requests wait for the owner
the owner has merged or closed one of them
22 #22 (pull request #32, waiting for a person)
23 #23 (pull request #33, waiting for a person; pull request #36, waiting for a person)
24 #24 (pull request #34, waiting for a person)
25 #25 (pull request #35, waiting for a person)"

scenario "a ticket with one pull request waiting for the owner and another in review is still being checked"
github
full "20 #20 (being built)" "21 #21 (being built)" "26 #26 (being built)" "27 #27 (being built)" \
  "22 #22 (pull request #32, waiting for a person; pull request #36)"
expect_status 0
expect_output "5 tickets are being built or checked"
expect_output "22 #22 (pull request #32, waiting for a person; pull request #36)"

scenario "a factory pull request that names no ticket is counted with those being built"
github
full "20 #20 (being built)" "21 #21 (being built)" "26 #26 (being built)" "27 #27 (being built)" \
  "- pull request #120, which names no ticket"
expect_status 0
expect_output "5 tickets are being built or checked"
expect_output "- pull request #120, which names no ticket"

scenario "a factory pull request that names no ticket and waits for the owner is counted with those that wait"
github
full "20 #20 (being built)" "21 #21 (being built)" "26 #26 (being built)" "27 #27 (being built)" \
  "- pull request #120, which names no ticket, waiting for a person"
expect_status 0
expect_lines ""
full "22 #22 (pull request #32, waiting for a person)" "23 #23 (pull request #33, waiting for a person)" \
  "24 #24 (pull request #34, waiting for a person)" "25 #25 (pull request #35, waiting for a person)" \
  "- pull request #120, which names no ticket, waiting for a person"
expect_output "5 pull requests wait for the owner"
expect_output "- pull request #120, which names no ticket, waiting for a person"

scenario "an interrupted ticket that waits with ready holds no slot: beside four being built a further build may start"
github
full "20 #20 (being built)" "21 #21 (pull request #31)" "24 #24 (being built)" "25 #25 (pull request #35)" \
  "23 #23 (waiting with ready; draft pull request #33, left unfinished)" \
  "26 #26 (waiting with ready; draft pull request #36, left unfinished)"
expect_status 0
expect_lines ""

scenario "an interrupted ticket that waits with ready is not named among the five that hold the slots"
github
full "20 #20 (being built)" "21 #21 (pull request #31)" "24 #24 (being built)" "25 #25 (pull request #35)" \
  "23 #23 (waiting with ready; draft pull request #33, left unfinished)" "27 #27 (being built, in draft pull request #37)"
expect_status 0
expect_lines "5 tickets are being built or checked
one of them has merged, been closed or been flagged for a person
20 #20 (being built)
21 #21 (pull request #31)
24 #24 (being built)
25 #25 (pull request #35)
27 #27 (being built, in draft pull request #37)"

scenario "prints nothing when nothing is in progress"
github
run "$scripts/in-progress.sh"
expect_status 0
expect_lines ""

scenario "an issue labelled in-progress with no pull request yet is being built"
github
echo '[{"number":64}]' > "$T/issues"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "64 #64 (being built)"

scenario "a pull request labelled in-progress is not a ticket being built"
github
echo '[{"number":64},{"number":112,"pull_request":{}}]' > "$T/issues"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "64 #64 (being built)"

scenario "a ticket and the pull request from its branch are one line, not two"
github
echo '[{"number":64},{"number":70}]' > "$T/issues"
pulls_are "$(pull 112 feat/64-three-tickets-in-progress)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "64 #64 (pull request #112)
70 #70 (being built)"

scenario "a factory pull request waiting for the owner is in progress, though its ticket is not in-progress"
github
pulls_are "$(pull 111 fix/57-fits-main app/claude needs-human)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "57 #57 (pull request #111, waiting for a person)"

scenario "a draft whose ticket is in-progress is a build still running"
github
echo '[{"number":70}]' > "$T/issues"
pulls_are "$(pull 130 feat/70-other-ticket app/claude "" true)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "70 #70 (being built, in draft pull request #130)"

scenario "a draft whose ticket is not in-progress was left unfinished, and is still in progress"
github
pulls_are "$(pull 131 feat/71-other-ticket app/claude "" true)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "71 #71 (draft pull request #131, left unfinished)"

scenario "a draft left unfinished whose ticket waits with ready is listed as waiting, and one without ready as before"
github
echo '[{"number":71},{"number":73},{"number":131,"pull_request":{}}]' > "$T/ready"
pulls_are "$(pull 131 feat/71-other-ticket app/claude "" true)" "$(pull 132 feat/72-third-ticket app/claude "" true)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "71 #71 (waiting with ready; draft pull request #131, left unfinished)
72 #72 (draft pull request #132, left unfinished)"

scenario "ready on a ticket whose draft is being built, or whose pull request is ready for review, changes nothing"
github
echo '[{"number":70},{"number":64}]' > "$T/issues"
echo '[{"number":70},{"number":64}]' > "$T/ready"
pulls_are "$(pull 130 feat/70-other-ticket app/claude "" true)" "$(pull 112 feat/64-three-tickets-in-progress)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "64 #64 (pull request #112)
70 #70 (being built, in draft pull request #130)"
expect_no_call "labels=ready"

scenario "stops when the issues labelled ready cannot be read: a draft left unfinished is not said to hold a slot"
github
pulls_are "$(pull 131 feat/71-other-ticket app/claude "" true)"
echo "api repos/{owner}/{repo}/issues?state=open&labels=ready" > "$T/fail"
run "$scripts/in-progress.sh"
expect_status 1
expect_output "The issues labelled ready could not be read from GitHub"
expect_no_output "#71"

scenario "a person's pull request is not in progress, whatever its branch is called"
github
pulls_are "$(pull 30 feat/12-export-forecast-csv ada)" "$(pull 31 my-idea ada)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines ""

scenario "a factory pull request whose branch names no ticket is in progress by itself"
github
echo '[{"number":64}]' > "$T/issues"
pulls_are "$(pull 120 chore/tidy-12-things)" "$(pull 121 12-no-type)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "64 #64 (being built)
- pull request #120, which names no ticket
- pull request #121, which names no ticket"

scenario "a factory pull request whose branch names no ticket waits for the owner once it is ready for review and flagged"
github
pulls_are "$(pull 120 chore/tidy-12-things app/claude needs-human)" "$(pull 121 12-no-type app/claude needs-human true)"
run "$scripts/in-progress.sh"
expect_status 0
expect_lines "- pull request #120, which names no ticket, waiting for a person
- pull request #121, which names no ticket"

scenario "only open issues and open pull requests are asked for"
github
run "$scripts/in-progress.sh"
expect_call "gh api repos/{owner}/{repo}/issues?state=open&labels=in-progress"
expect_call "gh pr list --state open"

scenario "stops when the issues cannot be read: that is not 'nothing in progress'"
github
pulls_are "$(pull 111 fix/57-fits-main)"
echo "api repos/{owner}/{repo}/issues?state=open&labels=in-progress" > "$T/fail"
run "$scripts/in-progress.sh"
expect_status 1
expect_output "The issues labelled in-progress could not be read from GitHub"
expect_no_output "#57"

scenario "stops when the pull requests cannot be read, and prints no line"
github
echo '[{"number":64}]' > "$T/issues"
echo "pr list" > "$T/fail"
run "$scripts/in-progress.sh"
expect_status 1
expect_output "The open pull requests could not be read from GitHub"
expect_no_output "#64"

scenario "stops when GitHub answers with something that is not a list"
github
echo '{"message":"Server Error"}' > "$T/pulls"
run "$scripts/in-progress.sh"
expect_status 1
expect_output "could not be read, so it is not known what is in progress"
