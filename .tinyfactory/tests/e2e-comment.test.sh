#!/usr/bin/env bash
# Tests for e2e-comment.sh: the comment that links a run's end-to-end results and names each test that failed.
. "$(dirname "$0")/helpers.sh"

head=abc1234def5678900000000000000000000000aa
first="End-to-end tests ran against https://b.vercel.app. Screenshots and test results - https://x/artifact"

# test_at <width> <status> [message]...: one Playwright project's run of a test, with a try for each message.
test_at() {
  local width="$1" status="$2"
  shift 2
  jq -nc --arg width "$width" --arg status "$status" \
    '{projectName: $width, status: $status, results: ($ARGS.positional | map({status: "failed", error: {message: .}}))}' --args "$@"
}
# spec <file> <line> <title> <test>...: a test in the report, with its run at each width.
specs=""
spec() {
  local file="$1" line="$2" title="$3"
  shift 3
  specs+=$(jq -nc --arg file "$file" --argjson line "$line" --arg title "$title" '$ARGS.positional | map(fromjson) |
    {title: $title, file: $file, line: $line, tests: .}' --args "$@")$'\n'
}
# report: the specs, each file a suite and each file holding a describe block, as Playwright nests them.
report() {
  jq -sc '{suites: (group_by(.file) | map({title: .[0].file, file: .[0].file, specs: [],
    suites: [{title: "describe", file: .[0].file, specs: .}]}))}' <<<"$specs" > "$T/results.json"
  specs=""
}
comment() { run "$scripts/e2e-comment.sh" "$1" "$head" https://b.vercel.app https://x/artifact "$T/results.json"; }
expect_comment() {
  [ "$out" = "$1" ] || fail "expected the comment:
$1
got:
$out"
}

scenario "a failed run starts by counting its failed tests, then names each once, with its file, line, the widths it failed at and its first error line"
spec acceptance/12-join.spec.ts 8 "AC1: a visitor joins the waitlist" \
  "$(test_at mobile unexpected $'Error: expect(locator).toBeVisible() failed\n\nLocator: getByRole(heading)')" \
  "$(test_at desktop unexpected 'Error: expect(locator).toBeVisible() failed')"
spec acceptance/12-join.spec.ts 20 "AC2: the form says thanks" "$(test_at mobile expected)" "$(test_at desktop expected)"
spec acceptance/12-join.spec.ts 30 "AC3: passed on its retry" "$(test_at mobile flaky 'Error: once')" "$(test_at desktop expected)"
spec acceptance/12-join.spec.ts 40 "AC4: skipped" "$(test_at mobile skipped)" "$(test_at desktop skipped)"
spec smoke.spec.ts 3 "the home page loads" "$(test_at mobile expected)" "$(test_at desktop unexpected 'Test timeout of 30000ms exceeded.')"
report
comment false
expect_status 0
expect_comment "2 end-to-end tests failed:

- **AC1: a visitor joins the waitlist** (acceptance/12-join.spec.ts:8, at mobile and desktop width): Error: expect(locator).toBeVisible() failed
- **the home page loads** (smoke.spec.ts:3, at desktop width): Test timeout of 30000ms exceeded.

$first"

scenario "a run that passed names no test, and names its commit for needs-e2e.sh"
spec smoke.spec.ts 3 "the home page loads" "$(test_at mobile flaky 'Error: once')" "$(test_at desktop unexpected 'Error: stale')"
report
comment true
expect_status 0
expect_comment "End-to-end tests passed for $head against https://b.vercel.app. Screenshots and test results - https://x/artifact"

scenario "the error line is the first that holds text in the last try's message, without colour codes, cut to 300 characters"
long=$(printf 'y%.0s' $(seq 1 400))
spec smoke.spec.ts 3 "colour" "$(test_at mobile unexpected 'Error: first try' $'\n  \n\e[31mError: \e[2mexpect\e[22m(page) failed\e[39m  \nCall log:')"
spec smoke.spec.ts 9 "long" "$(test_at mobile unexpected "$long")"
report
comment false
expect_status 0
grep -qxF -- "- **colour** (smoke.spec.ts:3, at mobile width): Error: expect(page) failed" <<<"$out" \
  || fail "expected the last try's first line of text, without colour codes"
grep -qxF -- "- **long** (smoke.spec.ts:9, at mobile width): ${long:0:300}" <<<"$out" || fail "expected a long error line cut to 300 characters"

scenario "a title, file and error line are shown as text on one line, and hold no mention that would start an agent run"
spec 'acceptance/12_a*b.spec.ts' 8 $'AC1: `code` *bold* [link](x) <b>\nnext line @claude' \
  "$(test_at mobile unexpected 'Error: @claude _look_ at <this>')"
report
comment false
expect_status 0
grep -qxF -- '- **AC1: \`code\` \*bold\* \[link\](x) \<b\> next line claude** (acceptance/12\_a\*b.spec.ts:8, at mobile width): Error: claude \_look\_ at \<this\>' <<<"$out" \
  || fail "expected each Markdown character escaped, the title on one line and no mention"

scenario "names at most 50 failed tests, and counts the rest"
for n in $(seq 1 52); do spec smoke.spec.ts "$n" "test $n" "$(test_at mobile unexpected 'Error: down')"; done
report
comment false
expect_status 0
[ "$(grep -c '^- \*\*test ' <<<"$out")" -eq 50 ] || fail "expected 50 failed tests named, found $(grep -c '^- \*\*test ' <<<"$out")"
grep -qxF -- "- **test 50** (smoke.spec.ts:50, at mobile width): Error: down" <<<"$out" || fail "expected the 50th failed test named"
[ "$(head -n 1 <<<"$out")" = "52 end-to-end tests failed:" ] || fail "expected the comment to start by counting all 52 failed tests"
grep -qxF -- "- and 2 more, which the test results name" <<<"$out" || fail "expected the list to end by counting the 2 tests it does not name"

scenario "a test that failed with no error message says so"
spec smoke.spec.ts 3 "no message" "$(test_at mobile unexpected)"
report
comment false
expect_status 0
[ "$(head -n 1 <<<"$out")" = "1 end-to-end test failed:" ] || fail "expected one failed test counted in the singular"
grep -qxF -- "- **no message** (smoke.spec.ts:3, at mobile width): no error message" <<<"$out" || fail "expected the test named, with no error message"

scenario "a failed run whose report names no failed test says that the job's log names what failed"
spec smoke.spec.ts 3 "the home page loads" "$(test_at mobile expected)" "$(test_at desktop flaky 'Error: once')"
report
comment false
expect_status 0
expect_comment "$first

Playwright's report names no failed test, so the job's log says what failed."

scenario "a report that is missing or not JSON is said so, and the comment still links the artifact"
comment false
expect_status 0
expect_comment "$first

Playwright's report, $T/results.json, could not be read, so the failed tests are not named here. The job's log names them."
echo 'Error: no tests found' > "$T/results.json"
comment false
expect_status 0
grep -qF "could not be read, so the failed tests are not named here" <<<"$out" || fail "expected a report that is not JSON said to be unreadable"

scenario "stops when it is not given all five arguments"
run "$scripts/e2e-comment.sh" false "$head" https://b.vercel.app https://x/artifact
expect_status 1
expect_output "Usage: e2e-comment.sh"
