#!/usr/bin/env bash
# Tests for ci.yml's jobs: which job each waits for, what each runs or skips on, and what e2e checks out and reports.
. "$(dirname "$0")/helpers.sh"

job() { awk -v job="  $1:" '$0 == job { on = 1; next } /^  [a-z0-9-]+:$/ { on = 0 } on' "$root/.tinyfactory/workflows/ci.yml"; }
needs() { job "$1" | sed -n 's/^    needs: //p'; }
# step <job> <name>: the step's lines, read from the source, so a change there fails here.
step() { job "$1" | awk -v first="      - name: $2" '$0 == first { on = 1; print; next } /^      (- |#)/ { on = 0 } on'; }
# As GitHub runs a step: the first command that fails stops it.
run_step() { run bash --noprofile --norc -eo pipefail -c "$(sed -n '/^        run: |$/,$p' <<<"$1" | sed '1d; s/^          //')"; }
draft="github.event.pull_request.draft == false"

# A change to the order must fail here: a review that waits for `checks` again costs every run its length.
scenario "ci.yml starts the reviews when e2e has passed, without waiting for checks"
[ "$(needs review)" = e2e ] || fail "expected the review job to need e2e alone, got: $(needs review)"
# With a status function in its condition it would have to name e2e's result, or run after a failed e2e.
! job review | grep '^    if:' | grep -qE 'always\(|cancelled\(|failure\(|success\(' \
  || fail "expected the review job to carry no status function, so that a failed or skipped e2e skips it"

scenario "ci.yml lets a pull request merge only when every job passed, and starts a fix round when any failed"
for last in merge start-fix; do
  [ "$(needs "$last")" = "[checks, e2e, review]" ] || fail "expected $last to need every other job, got: $(needs "$last")"
done
# With a status function it would have to name each job's result, or run after one that failed, was skipped or was
# cancelled by a newer push.
! job merge | grep '^    if:' | grep -qE 'always\(|cancelled\(|failure\(|success\(' \
  || fail "expected merge to carry no status function, so that a job that failed, was skipped or was cancelled skips it"
fix=$(job start-fix | sed -n '/^    if: >-$/,/^    runs-on:/p')
for failed in checks e2e review; do
  grep -qF "needs.$failed.result == 'failure'" <<<"$fix" || fail "expected start-fix to run when $failed failed"
done

# GitHub runs a job whose condition holds `always()` in a run that was cancelled.
scenario "ci.yml starts no fix round in a run a newer push cancelled, though a job had failed before it"
grep -q '^      !cancelled() && ' <<<"$fix" || fail "expected start-fix to begin its condition with !cancelled(), got: $fix"
! grep -q 'always()' <<<"$fix" || fail "expected start-fix not to run on always(), which holds in a cancelled run"

# The pull request's number alone names the group, so the runs of two commits of one pull request share it (#746).
# A draft's run skips every job, and a push also marked ready can start it after the real one (#205). A rerun may be an
# older commit's.
scenario "ci.yml cancels a pull request's run in progress when a newer commit's run starts, unless that run is a draft's or a rerun"
group=$(sed -n '/^concurrency:$/,/^[a-z]/p' "$root/.tinyfactory/workflows/ci.yml")
grep -qxF '  group: ci-${{ github.event.pull_request.number }}' <<<"$group" || fail "expected one group for each pull request, got: $group"
grep -qxF "  cancel-in-progress: \${{ github.event.pull_request.draft == false && github.run_attempt == '1' }}" <<<"$group" \
  || fail "expected a first attempt that is no draft's to cancel the run in progress, and a draft's or a rerun to cancel none, got: $group"

scenario "ci.yml posts no end-to-end comment in a run a newer push cancelled"
proof=$(job e2e | sed -n '/^      - name: Link the visual proof on the pull request$/,/^      - /s/^        if: //p')
grep -qF '!cancelled() && ' <<<"$proof" || fail "expected the visual proof's comment to wait on !cancelled(), got: $proof"
! grep -q 'always()' <<<"$proof" || fail "expected the visual proof's comment not to run on always(), which holds in a cancelled run"

# A job stopped at its time limit is cancelled, and nothing else in the run said so (#898).
limit_step="Tell whether this job stopped at its time limit"
report_step="Say that the end-to-end tests were stopped at the time limit"
# stopped <seconds>: runs e2e's time-limit step as the job would, cancelled so many seconds after its first step.
stopped() {
  : > "$T/output"
  STARTED=$(( $(date +%s) - $1 )) GITHUB_OUTPUT="$T/output" LIMIT_MINUTES="$limit" run_step "$(step e2e "$limit_step")"
}
# reported: e2e's step that reports the stop, run for pull request #7 at commit abc1234…, whose head is $T/pr-head.
# $T/fail lists the gh calls, by their first words, that fail; $T/posted keeps what was posted.
reported() {
  stub gh '
    while IFS= read -r words; do
      case "$*" in "$words"*) echo "gh: failed: $*" >&2; exit 1 ;; esac
    done < "$T/fail"
    case "$*" in
      "api repos/owner/repo/pulls/7 --jq .head.sha") cat "$T/pr-head" ;;
      "pr comment 7 --body "*) printf "%s\n" "$5" >> "$T/posted" ;;
      *) exit 1 ;;
    esac'
  : > "$T/posted"
  PR=7 HEAD_SHA=abc1234567890 GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=900 \
    run_step "$(step e2e "$report_step")"
}

scenario "ci.yml tells e2e stopped at its time limit apart from e2e cancelled before it"
found=$(step e2e "$limit_step")
grep -qx '        if: cancelled()' <<<"$found" || fail "expected the step to run only when the job was cancelled"
grep -qx '        id: time-limit' <<<"$found" || fail "expected the step to be the one the report reads"
# shellcheck disable=SC2016
grep -qxF '          STARTED: ${{ steps.started.outputs.time }}' <<<"$found" || fail "expected the step to read when the job started"
step e2e "Note when the job started" | grep -q '^        if:' && fail "expected e2e to note when it started in every repository"
limit=$(sed -n 's/^          LIMIT_MINUTES: \([0-9]*\) .*/\1/p' <<<"$found")
job e2e | grep -qx "    timeout-minutes: $limit" || fail "expected the step's limit to be the job's timeout-minutes, got: ${limit:-none}"
# GitHub stops the job its limit after the job starts, a few seconds before its first step notes the time.
stopped "$((limit * 60 - 5))"
expect_status 0
grep -qx 'reached=true' "$T/output" || fail "expected a job cancelled at its limit to be told as stopped at it"
stopped "$(((limit - 2) * 60))"
expect_status 0
[ ! -s "$T/output" ] || fail "expected a job a newer push cancelled before its limit not to be told as stopped at it"

scenario "ci.yml tells nothing of e2e cancelled before it noted when it started"
: > "$T/output"
STARTED="" GITHUB_OUTPUT="$T/output" LIMIT_MINUTES=25 run_step "$(step e2e "$limit_step")"
expect_failure
expect_output "This job was cancelled before it noted when it started"
[ ! -s "$T/output" ] || fail "expected nothing to be told about the limit"

scenario "ci.yml comments on a pull request whose e2e was stopped at its time limit"
found=$(step e2e "$report_step")
grep -qxF "        if: cancelled() && steps.time-limit.outputs.reached == 'true'" <<<"$found" \
  || fail "expected the report only for a job that ran its whole limit"
[ "$(job e2e | grep -n -xF "      - name: $limit_step" | cut -d: -f1)" -lt "$(job e2e | grep -n -xF "      - name: $report_step" | cut -d: -f1)" ] \
  || fail "expected the job to tell whether it stopped at its limit before it reports the stop"
: > "$T/fail"; echo abc1234567890 > "$T/pr-head"
reported
expect_status 0
grep -qxF "**End-to-end tests not finished.** Run the cancelled job again in https://github.com/owner/repo/actions/runs/900." "$T/posted" \
  || fail "expected the comment to begin with what the owner must do, got: $(cat "$T/posted")"
grep -qF "The e2e job was stopped at its time limit for abc1234567890, so the reviews did not start, no fix round starts" "$T/posted" \
  || fail "expected the comment to say the job was stopped at its time limit, got: $(cat "$T/posted")"

scenario "ci.yml fails e2e's report when the comment cannot be posted"
echo "pr comment" > "$T/fail"; echo abc1234567890 > "$T/pr-head"
reported
expect_failure
expect_output "gh: failed: pr comment 7"

scenario "ci.yml says nothing of a run a newer push cancelled in e2e's last minute"
: > "$T/fail"; echo 6666666666666666 > "$T/pr-head"
reported
expect_status 0
expect_output "6666666 was pushed after abc1234 and cancelled this run"
[ ! -s "$T/posted" ] || fail "expected no comment, got: $(cat "$T/posted")"

scenario "ci.yml reports e2e stopped at its time limit when the pull request's head cannot be read"
echo "api repos/owner/repo/pulls/7" > "$T/fail"
reported
expect_status 0
grep -qF "The e2e job was stopped at its time limit" "$T/posted" || fail "expected the stop reported, got: $(cat "$T/posted")"

scenario "ci.yml runs nothing on a draft: each job that needs no other carries the condition"
for first in checks e2e; do
  [ -z "$(needs "$first")" ] || fail "expected $first to need no job, got: $(needs "$first")"
  job "$first" | grep -q "^    if: $draft" || fail "expected $first to be skipped for a draft"
done

# Tests of GitHub's merge with main fail against a preview that lacks main's newer features.
scenario "ci.yml runs the end-to-end tests of the commit whose preview it waits for"
tested=$(job e2e | sed -n '/^      - uses: actions\/checkout@/,/^      - /s/^          ref: //p')
deployed=$(job e2e | sed -n '/^      - name: Wait for the Vercel preview$/,/^      - name: /s/^          HEAD_SHA: //p')
[ -n "$deployed" ] || fail "expected the step that waits for the preview to name the commit it waits for"
[ "$tested" = "$deployed" ] || fail "expected e2e to check out the commit whose preview it waits for ($deployed), got: ${tested:-no ref, which is the merge with main}"

# needs-e2e.sh answers that a change to one page runs the end-to-end tests; this is which of them run.
scenario "ci.yml runs every end-to-end test for a change to one page, four files at a time"
command=$(job e2e | sed -n '/^      - name: Playwright against the preview$/,/^      - /s/^        run: //p')
grep -qE -- '(^| )--workers=4( |$)' <<<"$command" || fail "expected the end-to-end tests to run on four workers, got: ${command:-no command}"
# Playwright lists what the command would run, and needs no browser or preview to do it.
# The repository the factory is published from has no app to list.
if [ -f "$root/apps/web/package.json" ]; then
  real pnpm node
  # Read from the file by its path, so a change to the script starts this test file.
  script=$(awk '{ print $2 }' <<<"$command")
  jq -e --arg script "$script" '.scripts[$script]' "$root/package.json" > /dev/null \
    || fail "expected the root's package.json to hold the script $script, which ci.yml runs"
  listed=$(cd "$root" && $command --list 2>&1) || fail "expected Playwright to list the tests of: $command, got: $listed"
  total=$(cd "$root/apps/web" && pnpm exec playwright test --list 2>&1 | sed -n 's/^Total: //p')
  [ -n "$total" ] && grep -qxF "Total: $total" <<<"$listed" || fail "expected $command to run all $total, got: $(grep '^Total:' <<<"$listed")"
fi
