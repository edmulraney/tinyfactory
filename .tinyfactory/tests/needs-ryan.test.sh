#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/needs-ryan.sh: whether Ryan reviews a pull request.
. "$(dirname "$0")/helpers.sh"

# a_branch <path>...: main holds a script and a guide, and the branch `feature` changes each path given.
a_branch() {
  git init -q -b main .
  mkdir -p docs
  echo "echo hi" > merge-group.sh
  echo "# Guide" > docs/guide.md
  git add . && git commit -q -m "start"
  git checkout -q -b feature
  local path
  for path in "$@"; do mkdir -p "$(dirname "$path")"; echo "changed" >> "$path"; done
  git add . && git commit -q --allow-empty -m "change"
  head=$(git rev-parse HEAD)
  git checkout -q main
}
# Only what the script printed on stdout: what the workflow writes to the step's outputs.
decide() {
  run "$scripts/needs-ryan.sh" main "$head"
  result=$("$scripts/needs-ryan.sh" main "$head" 2>/dev/null) || true
}
expect_result() { [ "$result" = "$1" ] || fail "expected stdout to be exactly \"$1\", got \"$result\""; }

scenario "Adam alone reviews a pull request of Markdown files alone"
a_branch README.md docs/guide.md .claude/skills/write/SKILL.md
decide
expect_status 0
expect_result "reviews=false"
expect_output "changes Markdown files alone, so Adam reviews it and Ryan does not."

scenario "Ryan reviews when one file of code changes beside Markdown files"
a_branch README.md merge-group.sh docs/guide.md
decide
expect_status 0
expect_result "reviews=true"
expect_output "changes more than Markdown files (merge-group.sh), so Ryan reviews it."

scenario "Ryan reviews a script renamed to a Markdown file"
a_branch
git checkout -q feature && git mv merge-group.sh ship.md && git commit -q -m "rename" && head=$(git rev-parse HEAD) && git checkout -q main
decide
expect_result "reviews=true"

scenario "Ryan reviews a file whose name only holds .md"
a_branch docs/notes.mdx
decide
expect_result "reviews=true"

scenario "Ryan reviews what main changed after the branch left it, by the branch's own change alone"
a_branch docs/guide.md
echo "changed" >> merge-group.sh && git commit -q -am "main moves on"
decide
expect_result "reviews=false"

scenario "Ryan reviews a branch that changes no file"
a_branch
decide
expect_status 0
expect_result "reviews=true"
expect_output "changes no file from main, so Ryan reviews it as he would any other."

scenario "Ryan reviews when git cannot list the files, and it says why"
a_branch docs/guide.md
head=0123456789abcdef0123456789abcdef01234567
decide
expect_status 0
expect_result "reviews=true"
expect_output "Git could not list the files 0123456 changes from main, so Ryan reviews it."

scenario "stops when it is given no commit"
run "$scripts/needs-ryan.sh" main
expect_failure
expect_output "Usage: needs-ryan.sh <base-ref> <head-sha>"

job() { awk -v job="  $1:" '$0 == job { on = 1; next } /^  [a-z0-9-]+:$/ { on = 0 } on' "$root/.tinyfactory/workflows/ci.yml"; }
step_named() { job review | awk -v name="      - name: $1" '$0 == name { on = 1; print; next } on && /^      (- |#)/ { exit } on'; }

# The pull request's own copy of the script could leave Ryan out of its review.
scenario "ci.yml asks it in the review job, from the base's checkout, unless Ryan's pass was carried"
ryan=$(step_named "Does Ryan review?")
grep -qxF '        id: ryan' <<<"$ryan" || fail "expected the step the reviews read to be called ryan"
grep -qxF "        if: steps.carry-ryan.outputs.carried != 'true'" <<<"$ryan" || fail "expected no answer when Ryan's pass was carried"
grep -qxF '        run: .tinyfactory/scripts/needs-ryan.sh "origin/$BASE" "$HEAD_SHA" >> "$GITHUB_OUTPUT"' <<<"$ryan" \
  || fail "expected the step to write the answer to its outputs"
grep -qxF '          HEAD_SHA: ${{ github.event.pull_request.head.sha }}' <<<"$ryan" || fail "expected the step to be given the commit the run began for"
grep -qxF '          BASE: ${{ github.base_ref }}' <<<"$ryan" || fail "expected the step to be given the pull request's base branch"
[ "$(job review | grep -A3 -F 'uses: actions/checkout@' | grep -F 'ref:')" = '          ref: ${{ github.base_ref }}' ] \
  || fail "expected the review job to check out the base, whose copy of the script runs"
! job e2e | grep -qF 'needs-ryan.sh' || fail "expected e2e, which checks out the pull request, not to ask it"
[ "$(job review | grep -c 'steps.carry-ryan.outputs')" = 1 ] || fail "expected every step after the carry to ask the ryan step, not the carry"
grep -qxF "        if: steps.ryan.outputs.reviews == 'true'" <<<"$(step_named "Find Ryan's last verdict and what was pushed since")" \
  || fail "expected Ryan's last verdict read only when he reviews"
job review | grep -qF "\${{ steps.ryan.outputs.reviews == 'true' && 'ryan' || '' }} -- \\" || fail "expected Ryan's session started only when he reviews"
[ "$(job merge | grep -xF '    needs: [checks, factory-tests, tested-with-main, e2e, review]')" ] || fail "expected the merge gate to wait for the review job, whichever reviewers it ran"
