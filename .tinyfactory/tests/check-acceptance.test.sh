#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/check-acceptance.sh: every acceptance criterion of a ticket has a test.
. "$(dirname "$0")/helpers.sh"

dir="apps/web/e2e/acceptance"
src="apps/web/src"

ticket() {
  jq -n --arg body "$1" '{body: $body}' > "$T/issue.json"
  stub gh 'case "$*" in
    "issue view 12 --json body --jq"*) json "$(cat "$T/issue.json")" "$@" ;;
    *) echo "unexpected call: gh $*" >&2; exit 1 ;;
  esac'
}

two_criteria='## Change
Export the forecast.

## Acceptance criteria
- **AC1:** Given a forecast, when I press Export, then a CSV downloads.
- **AC2:** Given no forecast, then Export is disabled.

## Docs to update
None. AC9 is mentioned here and is not a criterion.'

spec() {
  local file="$dir/$1" from="$2" title
  shift 2
  mkdir -p "$dir"
  printf 'import { expect, test } from "%s";\n' "$from" > "$file"
  for title in "$@"; do
    printf 'test("%s", async ({ page }) => { await page.goto("/"); });\n' "$title" >> "$file"
  done
}

# unit <file under src> <declaration> <title>...: a Vitest file with one test of each title.
unit() {
  local file="$src/$1" declare="$2" title
  shift 2
  mkdir -p "$(dirname "$file")"
  printf 'import { expect, it, test } from "vitest";\n' > "$file"
  for title in "$@"; do
    printf '%s("%s", () => { expect(1).toBe(1); });\n' "$declare" "$title" >> "$file"
  done
}

key_and_other='## Acceptance criteria
### Key behaviours
- **AC1:** Given a report, when I press Export, then a CSV downloads.

### Other criteria
- **AC2:** Given no report, then Export is disabled.

## Docs to update
None.'

scenario "passes when every criterion has a test"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads" "AC2: Export is disabled"
run "$scripts/check-acceptance.sh" 12
expect_status 0
expect_output "All acceptance criteria of #12 have a test in $dir/12-export-forecast-csv.spec.ts."

scenario "names the criterion that has no test"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC2: …"'
expect_no_output 'No test titled "AC1: …"'
expect_no_output "AC9"

scenario "does not take a test for AC10 as the test for AC1"
ticket '## Acceptance criteria
- **AC1:** One.
- **AC10:** Ten.'
spec 12-export-forecast-csv.spec.ts ../test "AC10: ten"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC1: …"'
expect_no_output 'No test titled "AC10: …"'

scenario "does not take a criterion named in a comment for a test"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads"
echo '// AC2: Export is disabled, still to write' >> "$dir/12-export-forecast-csv.spec.ts"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC2: …"'

# A test declared any other way than plain test(...) is no proof of its criterion.
for modifier in skip fixme only fail describe; do
  scenario "names the criterion whose only test is test.$modifier"
  ticket "$two_criteria"
  spec 12-export-forecast-csv.spec.ts ../test "AC2: Export is disabled"
  printf 'test.%s("AC1: a CSV downloads", async ({ page }) => { await page.goto("/"); });\n' "$modifier" \
    >> "$dir/12-export-forecast-csv.spec.ts"
  run "$scripts/check-acceptance.sh" 12
  expect_status 1
  expect_output "AC1 has no test that counts"
  expect_output "test.$modifier("
  expect_no_output "AC2"
  expect_no_output "All acceptance criteria"
done

scenario "passes a criterion that has a plain test beside a test.fail of the same title"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads" "AC2: Export is disabled"
echo 'test.fail("AC1: a CSV downloads", async () => {});' >> "$dir/12-export-forecast-csv.spec.ts"
run "$scripts/check-acceptance.sh" 12
expect_status 0

# Nothing in an acceptance file is skipped, whatever its title.
scenario "fails a file whose tests sit inside a skipped group, naming the line"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads" "AC2: Export is disabled"
echo 'test.describe.skip("export", () => {});' >> "$dir/12-export-forecast-csv.spec.ts"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output "4:test.describe.skip("
expect_output "must not skip anything"
expect_no_output "has no test that counts"
expect_no_output "All acceptance criteria"

scenario "fails a file with a test that skips itself from inside"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads"
cat >> "$dir/12-export-forecast-csv.spec.ts" <<'SPEC'
test("AC2: Export is disabled", async ({ page }) => {
  test.fixme(true, "not built yet");
});
SPEC
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output '4:  test.fixme(true'
expect_output "must not skip anything"

scenario "fails when the ticket has criteria and no test anywhere, naming where to put one"
ticket "$two_criteria"
mkdir -p "$dir"
spec 13-other-ticket.spec.ts ../test "AC1: something else"
unit domain/report/index.test.ts it "#13 AC2: something else"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC1: …" in '"$dir/12-<slug>.spec.ts"', nor "#12 AC1: …" in a Vitest test under '"$src"'; looked in no file.'
expect_output 'No test titled "AC2: …"'

# A key behaviour runs in the browser; any other criterion may be a Vitest test titled with the ticket (decisions T924a).
scenario "passes a key behaviour in the browser and another criterion in a Vitest test, naming both files"
ticket "$key_and_other"
spec 12-export-report-csv.spec.ts ../test "AC1: a CSV downloads"
unit app/report/_components/export-button.test.tsx it "#12 AC2: Export is disabled"
run "$scripts/check-acceptance.sh" 12
expect_status 0
expect_output "have a test in $dir/12-export-report-csv.spec.ts, $src/app/report/_components/export-button.test.tsx."

scenario "passes a ticket whose criteria are all Vitest tests, in plain test() or it(), with no browser test"
ticket "$two_criteria"
unit domain/report/index.test.ts test "#12 AC1: a CSV downloads"
unit app/report/_components/export-button.test.tsx it "#12 AC2: Export is disabled"
run "$scripts/check-acceptance.sh" 12
expect_status 0

scenario "fails a key behaviour whose only test is a Vitest test"
ticket "$key_and_other"
unit domain/report/index.test.ts it "#12 AC1: a CSV downloads" "#12 AC2: Export is disabled"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output "AC1 is a key behaviour, so its test runs in the browser"
expect_no_output "AC2"

scenario "fails a key behaviour whose only browser test is skipped, naming how it is declared"
ticket "$key_and_other"
spec 12-export-report-csv.spec.ts ../test "AC2: Export is disabled"
echo 'test.skip("AC1: a CSV downloads", async () => {});' >> "$dir/12-export-report-csv.spec.ts"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output "AC1 has no test that counts"
expect_output "test.skip("

scenario "does not take another ticket's Vitest test, or a test for AC10, as the test for AC1"
ticket '## Acceptance criteria
- **AC1:** One.'
unit domain/report/index.test.ts it "#13 AC1: one" "#12 AC10: ten" "#120 AC1: one"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC1: …"'

scenario "does not take a Vitest test outside a test file"
ticket '## Acceptance criteria
- **AC1:** One.'
unit domain/report/fixtures.ts it "#12 AC1: one"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC1: …"'

# Vitest's own modifiers count no more than Playwright's.
for declaration in it.skip it.todo test.fails describe; do
  scenario "names the criterion whose only Vitest test is $declaration"
  ticket "$two_criteria"
  spec 12-export-report-csv.spec.ts ../test "AC2: Export is disabled"
  unit domain/report/index.test.ts "$declaration" "#12 AC1: a CSV downloads"
  run "$scripts/check-acceptance.sh" 12
  expect_status 1
  expect_output "AC1 has no test that counts"
  expect_output "$declaration("
  expect_no_output "All acceptance criteria"
done

# Nothing in a file that holds the ticket's tests is skipped.
for skip in "describe.skip(" "describe.todo(" "it.skipIf(process.env.CI)(" "it.runIf(false)("; do
  scenario "fails a Vitest file holding the ticket's test that calls $skip"
  ticket "$two_criteria"
  spec 12-export-report-csv.spec.ts ../test "AC1: a CSV downloads"
  unit domain/report/index.test.ts it "#12 AC2: Export is disabled"
  echo "$skip\"later\", () => {});" >> "$src/domain/report/index.test.ts"
  run "$scripts/check-acceptance.sh" 12
  expect_status 1
  expect_output "$src/domain/report/index.test.ts must not skip anything"
  expect_output "3:$skip"
done

scenario "stops when the Vitest tests cannot be searched: that is not a criterion with no test"
ticket "$two_criteria"
spec 12-export-report-csv.spec.ts ../test "AC1: a CSV downloads"
unit domain/report/index.test.ts it "#12 AC2: Export is disabled"
stub grep 'case "$1" in -rlE) echo "grep: apps/web/src: Input/output error" >&2; exit 2 ;; esac; exec "'"$_base/tools/grep"'" "$@"'
run "$scripts/check-acceptance.sh" 12
expect_failure
expect_output "Could not search $src for the Vitest tests of #12"
expect_no_output "No test titled"
expect_no_output "All acceptance criteria"

scenario "finds a criterion's test in either of a ticket's two files, and names both when one has none"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads"
spec 12-export-disabled.spec.ts ../test "AC2: Export is disabled"
run "$scripts/check-acceptance.sh" 12
expect_status 0
expect_output "have a test in $dir/12-export-disabled.spec.ts, $dir/12-export-forecast-csv.spec.ts."
ticket '## Acceptance criteria
- **AC1:** One.
- **AC2:** Two.
- **AC3:** Three.'
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'No test titled "AC3: …"'
expect_output "looked in $dir/12-export-disabled.spec.ts, $dir/12-export-forecast-csv.spec.ts."
expect_no_output 'No test titled "AC1: …"'

scenario "fails a skipped call and a Playwright import in a ticket's second file"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads" "AC2: Export is disabled"
spec 12-second-file.spec.ts @playwright/test "AC1: a CSV downloads"
echo 'test.skip("later", () => {});' >> "$dir/12-second-file.spec.ts"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output "$dir/12-second-file.spec.ts must import test and expect"
expect_output "$dir/12-second-file.spec.ts must not skip anything"

scenario "fails a file that takes test from Playwright, skipping the accessibility scan"
ticket "$two_criteria"
spec 12-export-forecast-csv.spec.ts @playwright/test "AC1: a CSV downloads" "AC2: Export is disabled"
run "$scripts/check-acceptance.sh" 12
expect_status 1
expect_output 'must import test and expect from "../test"'

scenario "passes a ticket with no acceptance criteria, and says so"
ticket '## Change
Rename a module.

## Docs to update
None.'
run "$scripts/check-acceptance.sh" 12
expect_status 0
expect_output "Issue #12 has no acceptance criteria to check."

scenario "stops when GitHub cannot be read: that is not a ticket with no criteria"
stub gh 'echo "gh: could not connect" >&2; exit 1'
spec 12-export-forecast-csv.spec.ts ../test "AC1: a CSV downloads"
run "$scripts/check-acceptance.sh" 12
expect_failure
expect_no_output "has no acceptance criteria to check"
expect_no_output "All acceptance criteria"
