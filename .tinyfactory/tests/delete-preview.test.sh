#!/usr/bin/env bash
# Tests for ci.yml's and flag-idle.yml's steps that delete preview database branches.
. "$(dirname "$0")/helpers.sh"

# job <workflow> <job>: the job's lines; step <workflow> <job> <name>: the step's; commands: what it runs.
job() { awk -v job="  $2:" '$0 == job { on = 1; next } /^  [a-z0-9-]+:$/ { on = 0 } on' "$root/.tinyfactory/workflows/$1"; }
step() { job "$1" "$2" | awk -v first="      - name: $3" '$0 == first { on = 1; print; next } /^      (- |#)/ { on = 0 } on'; }
commands() { sed -n '/^        run: |$/,$p' <<<"$1" | sed -e 1d -e 's/^          //'; }
after_e2e="Delete this preview's database branch once e2e has passed, unless the pull request changes a page"
scheduled="Delete the preview database branches of pull requests that are closed"
api=https://console.neon.tech/api/v2/projects/proj/branches
deleted() { echo "curl -fsS -X DELETE -H Authorization: Bearer key $api/$1"; }

# A call holding the text in $T/broken fails, in either stand-in.
broken() { printf '%s' "$1" > "$T/broken"; }
fails='[ ! -s "$T/broken" ] || [[ "$*" != *"$(cat "$T/broken")"* ]] || exit 1'
# neon: production, this pull request's preview, a closed pull request's, and another open one's, made in that order but
# the other one's before the closed one's; the account may have 10 branches.
neon() {
  echo '{"branches":[{"id":"br-production","name":"main","default":true,"created_at":"2026-11-01T00:00:00Z"},{"id":"br-preview","name":"preview/feat/598-race-label","default":false,"created_at":"2026-11-20T00:00:00Z"},{"id":"br-closed","name":"preview/feat/1-closed","default":false,"created_at":"2026-11-25T00:00:00Z"},{"id":"br-other","name":"preview/feat/2-other","default":false,"created_at":"2026-11-24T00:00:00Z"}]}' > "$T/branches"
  limit 10
  stub curl "$fails"'
  case "$*" in
    *"-X DELETE"*) ;;
    *"/projects/proj/branches") cat "$T/branches" ;;
    *"/projects/proj") echo "{\"project\":{\"id\":\"proj\",\"owner\":{\"branches_limit\":$(cat "$T/limit")}}}" ;;
    *) exit 1 ;;
  esac'
}
# limit <n>: the number of branches Neon allows the account.
limit() { echo "$1" > "$T/limit"; }
# changes <file>...: the files the pull request changes; by default none that a page is made of.
changes() { printf '%s\n' "$@" | jq -R '{filename: .}' | jq -s . > "$T/files"; }
# pull <number> <head sha> <git branch>: an open pull request.
pull() { jq -n --argjson number "$1" --arg sha "$2" --arg ref "$3" '{number: $number, head: {sha: $sha, ref: $ref}}' >> "$T/pulls"; }
# comment <number> <time> <body> [<author>]: a comment on that pull request, by github-actions[bot] unless named.
comment() {
  jq -n --arg time "$2" --arg body "$3" --arg login "${4:-github-actions[bot]}" \
    '{created_at: $time, body: $body, user: {login: $login}}' >> "$T/comments-$1"
}
# github <head sha>: the pull request's head is that commit. Unless pull has listed others, the open pull requests are
# this one, #7 on feat/598, and #2 on feat/2, whose head sha2's tests passed.
github() {
  [ -f "$T/files" ] || changes apps/web/src/domain/waitlist/join.ts
  if [ ! -f "$T/pulls" ]; then
    pull 7 "$1" feat/598-race-label
    pull 2 sha2 feat/2-other
    comment 2 2026-11-26T00:00:00Z "End-to-end tests passed for sha2 against https://preview."
  fi
  echo "$1" > "$T/head"
  stub gh "$fails"'
  case "$*" in
    *pulls/7/files*) json "$(cat "$T/files")" "$@" ;;
    *pulls/7*) cat "$T/head" ;;
    *pulls?state=open*) json "$(jq -s . "$T/pulls")" "$@" ;;
    *issues/*/comments*) n="$*"; n=${n#*issues/}; n=${n%%/*}; json "$(jq -s . "$T/comments-$n" 2>/dev/null || echo "[]")" "$@" ;;
    *) exit 1 ;;
  esac'
}
# As GitHub runs a step that names no shell: bash -e, without pipefail.
step_runs() {
  run env NEON_API_KEY=key NEON_PROJECT_ID=proj GH_TOKEN=token GITHUB_REPOSITORY=owner/myapp PR=7 \
    BRANCH=feat/598-race-label HEAD_SHA=head123 bash --noprofile --norc -e -c "$1"
}
tested=$(commands "$(step ci.yml delete-preview "$after_e2e")")
swept=$(commands "$(step flag-idle.yml look "$scheduled")")

scenario "once the end-to-end tests have run, the pull request's preview database branch is deleted, and no other"
neon; github head123
step_runs "$tested"
expect_status 0
expect_calls 1 "$(deleted br-preview)"
expect_no_call "$(deleted br-production)"
expect_no_call "$(deleted br-other)"
expect_output "deleted preview/feat/598-race-label: its end-to-end tests have run"

scenario "a push since the tested commit keeps the branch its build uses, and asks Neon nothing"
neon; github newer45
step_runs "$tested"
expect_status 0
expect_no_call "console.neon.tech"
expect_output "kept preview/feat/598-race-label: newer45 was pushed after head123"

scenario "a pull request with no preview branch deletes nothing"
neon; github head123
echo '{"branches":[{"id":"br-production","name":"main","default":true}]}' > "$T/branches"
step_runs "$tested"
expect_status 0
expect_no_call "-X DELETE"
expect_output "preview/feat/598-race-label does not exist"

scenario "a pull request that changes an API route, a test or other app code has its branch deleted"
neon
changes apps/web/src/app/api/health/route.ts apps/web/src/app/_components/version.test.tsx apps/web/src/db/schema.ts
github head123
step_runs "$tested"
expect_status 0
expect_calls 1 "$(deleted br-preview)"
expect_output "deleted preview/feat/598-race-label"

for page in apps/web/src/app/page.tsx apps/web/src/app/_components/waitlist-form.tsx apps/web/src/components/ui/button.tsx; do
  scenario "a pull request that changes a page ($page) keeps its branch, and Neon below its limit loses none"
  neon
  changes apps/web/src/db/schema.ts "$page"
  github head123
  step_runs "$tested"
  expect_status 0
  expect_no_call "-X DELETE"
  expect_output "kept preview/feat/598-race-label: the pull request changes a page ($page)"
done

scenario "a page's branch kept with Neon at its limit deletes a closed pull request's branch first, so the next build finds one free"
neon; limit 4
changes apps/web/src/app/page.tsx
github head123
step_runs "$tested"
expect_status 0
expect_calls 1 "-X DELETE"
expect_calls 1 "$(deleted br-closed)"
expect_output "deleted preview/feat/1-closed: Neon held 4 of the 4 branches it allows"
expect_output "kept preview/feat/598-race-label: the pull request changes a page"

scenario "with no closed pull request's branch at the limit, the branch kept longest ago goes, and never one in tests"
neon; limit 5
# Each branch is listed and made in the order opposite to the one in which it was kept.
echo '{"branches":[{"id":"br-production","name":"main","default":true,"created_at":"2026-11-01T00:00:00Z"},{"id":"br-testing","name":"preview/feat/3-testing","default":false,"created_at":"2026-11-02T00:00:00Z"},{"id":"br-later","name":"preview/feat/4-later","default":false,"created_at":"2026-11-03T00:00:00Z"},{"id":"br-early","name":"preview/feat/5-early","default":false,"created_at":"2026-11-04T00:00:00Z"},{"id":"br-preview","name":"preview/feat/598-race-label","default":false,"created_at":"2026-11-20T00:00:00Z"}]}' > "$T/branches"
changes apps/web/src/app/page.tsx
pull 3 new3 feat/3-testing
pull 4 sha4 feat/4-later
pull 5 sha5 feat/5-early
pull 7 head123 feat/598-race-label
# #3's tests passed on an earlier commit, and a person, not e2e, wrote the line for its head: it is in tests.
comment 3 2026-11-21T00:00:00Z "End-to-end tests passed for old3 against https://preview."
comment 3 2026-11-21T01:00:00Z "End-to-end tests passed for new3 against https://preview." someone
comment 4 2026-11-28T00:00:00Z "End-to-end tests passed for sha4 against https://preview."
comment 5 2026-11-22T00:00:00Z "Fix round 1 of 3"
comment 5 2026-11-23T00:00:00Z "End-to-end tests were skipped for sha5. This repository holds no apps folder."
github head123
step_runs "$tested"
expect_status 0
expect_calls 1 "-X DELETE"
expect_calls 1 "$(deleted br-early)"
expect_output "deleted preview/feat/5-early: Neon held 5 of the 5 branches it allows"
expect_output "kept preview/feat/598-race-label"

scenario "at the limit, with every other preview's pull request in tests, nothing is deleted and the page's branch is kept"
neon; limit 4
echo '{"branches":[{"id":"br-production","name":"main","default":true,"created_at":"2026-11-01T00:00:00Z"},{"id":"br-testing","name":"preview/feat/3-testing","default":false,"created_at":"2026-11-02T00:00:00Z"},{"id":"br-other","name":"preview/feat/2-other","default":false,"created_at":"2026-11-03T00:00:00Z"},{"id":"br-preview","name":"preview/feat/598-race-label","default":false,"created_at":"2026-11-20T00:00:00Z"}]}' > "$T/branches"
changes apps/web/src/app/page.tsx
pull 2 sha2 feat/2-other
pull 3 sha3 feat/3-testing
pull 7 head123 feat/598-race-label
github head123
step_runs "$tested"
expect_status 0
expect_no_call "-X DELETE"
expect_output "kept preview/feat/598-race-label"

for broken in "pulls?state=open" "issues/2/comments"; do
  scenario "a failed read at the limit ($broken) fails the step and deletes nothing"
  neon; limit 4
  changes apps/web/src/app/page.tsx
  github head123
  broken "$broken"
  step_runs "$tested"
  [ "$status" -ne 0 ] || fail "expected the step to fail, got status 0"
  expect_no_call "-X DELETE"
done

scenario "a page's branch kept with Neon at its limit and no other preview's branch deletes nothing"
neon; limit 2
echo '{"branches":[{"id":"br-production","name":"main","default":true,"created_at":"2026-11-01T00:00:00Z"},{"id":"br-preview","name":"preview/feat/598-race-label","default":false,"created_at":"2026-11-20T00:00:00Z"}]}' > "$T/branches"
changes apps/web/src/app/page.tsx
github head123
step_runs "$tested"
expect_status 0
expect_no_call "-X DELETE"
expect_output "kept preview/feat/598-race-label"

scenario "a failed read of Neon's limit fails the step and deletes nothing"
neon
changes apps/web/src/app/page.tsx
github head123
stub curl 'case "$*" in *"/projects/proj/branches") cat "$T/branches" ;; *) exit 1 ;; esac'
step_runs "$tested"
[ "$status" -ne 0 ] || fail "expected the step to fail, got status 0"
expect_no_call "-X DELETE"
expect_no_output "kept preview/"

for broken in 'gh:pulls/7/files' 'gh:pulls/7' 'curl:/projects/proj/branches' 'curl:-X DELETE'; do
  scenario "a failed ${broken%%:*} call (${broken#*:}) after the tests fails the step"
  neon; github head123
  broken "${broken#*:}"
  step_runs "$tested"
  [ "$status" -ne 0 ] || fail "expected the step to fail, got status 0"
  expect_no_output "deleted preview/"
done

scenario "ci.yml deletes the branch once e2e passed, whether its tests ran or were skipped, in a job with no checkout"
deleting=$(job ci.yml delete-preview)
[ "$(sed -n 's/^    needs: //p' <<<"$deleting")" = e2e ] || fail "expected delete-preview to need e2e"
condition=$(sed -n 's/^    if: //p' <<<"$deleting")
# With a status function it would run after a failed, refused or skipped e2e, whose fix round needs the database.
! grep -qE 'always\(|cancelled\(|failure\(' <<<"$condition" \
  || fail "expected delete-preview to run only after a passed e2e, got: $condition"
# e2e's `run` output is `false` when it skipped the tests.
! grep -qF -- "needs.e2e.outputs" <<<"$condition" \
  || fail "expected delete-preview to run whether or not e2e ran the tests, got: $condition"
! grep -qE 'uses: actions/checkout|\.tinyfactory/scripts/' <<<"$deleting" \
  || fail "expected delete-preview to check out nothing and run no script, which an agent can change (decisions M15)"

scenario "on the schedule, a closed pull request's preview database branch is deleted, and an open one's kept"
neon; github head123
step_runs "$swept"
expect_status 0
expect_calls 1 "$(deleted br-closed)"
expect_no_call "$(deleted br-preview)"
expect_no_call "$(deleted br-other)"
expect_no_call "$(deleted br-production)"
expect_output "kept preview/feat/2-other: its pull request is open"
expect_output "deleted preview/feat/1-closed: no open pull request is built from its git branch"

scenario "once the pull requests merge, the schedule deletes the branch kept for a page and the one left by another"
neon
stub gh 'case "$*" in *pulls?state=open*) echo feat/2-other ;; *) exit 1 ;; esac'
step_runs "$swept"
expect_status 0
expect_calls 1 "$(deleted br-preview)"
expect_calls 1 "$(deleted br-closed)"
expect_no_call "$(deleted br-other)"

scenario "on the schedule, with no pull request open, every preview database branch is deleted, and production kept"
neon
stub gh 'case "$*" in *pulls?state=open*) ;; *) exit 1 ;; esac'
step_runs "$swept"
expect_status 0
expect_calls 3 "-X DELETE"
expect_no_call "$(deleted br-production)"

for broken in 'gh:pulls?state=open' 'curl:/projects/proj/branches'; do
  scenario "a failed ${broken%%:*} call (${broken#*:}) on the schedule deletes nothing"
  neon; github head123
  broken "${broken#*:}"
  step_runs "$swept"
  [ "$status" -ne 0 ] || fail "expected the step to fail, got status 0"
  expect_no_call "-X DELETE"
done

scenario "flag-idle.yml runs the clean-up on its schedule, before any checkout, and a failure keeps the idle tickets flagged"
grep -q '^  schedule:$' "$root/.tinyfactory/workflows/flag-idle.yml" || fail "expected flag-idle.yml to start on a schedule"
look=$(job flag-idle.yml look)
first=$(grep -n -F -- "- name: $scheduled" <<<"$look" | cut -d: -f1)
checkout=$(grep -n -F -- "uses: actions/checkout" <<<"$look" | head -n 1 | cut -d: -f1)
[ -n "$first" ] && [ "$first" -lt "${checkout:-0}" ] || fail "expected the clean-up before the checkout (decisions M15)"
grep -q '^        continue-on-error: true$' <<<"$(step flag-idle.yml look "$scheduled")" \
  || fail "expected a failed clean-up to let the rest of the job run"

