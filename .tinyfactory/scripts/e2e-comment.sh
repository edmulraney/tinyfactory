#!/usr/bin/env bash
# Prints the comment on a pull request's end-to-end tests, naming each failed test from Playwright's JSON report.
# Usage: e2e-comment.sh <passed: true|false> <head-sha> <preview-url> <artifact-url> <report>
#        Each failed test is named with its title, file, line, widths and first error line.
#        A report that cannot be read is said so in the comment, which still links the artifact.
set -euo pipefail

[ $# -eq 5 ] || { echo "Usage: e2e-comment.sh <passed: true|false> <head-sha> <preview-url> <artifact-url> <report>" >&2; exit 1; }
passed="$1"; head="$2"; preview="$3"; artifact="$4"; report="$5"

# needs-e2e.sh reads the commit a "passed" comment names.
if [ "$passed" = true ]; then
  echo "End-to-end tests passed for $head against $preview. Screenshots and test results - $artifact"
  exit 0
fi
echo "End-to-end tests ran against $preview. Screenshots and test results - $artifact"
echo

# The pull request's code wrote the report, so its text is shown as text: never Markdown, and never a mention that
# would start an agent run. A test that failed on its retry too is `unexpected`; one that passed on it is `flaky`.
if ! failed=$(jq -r '
    def text: gsub("\\s+"; " ") | gsub("(?<c>[\\[\\]\\\\`*_<>])"; "\\\(.c)") | gsub("@claude"; "claude");
    [ .. | objects | select(has("specs")) | .specs[]
      | (.tests // [] | map(select(.status == "unexpected"))) as $failed
      | select($failed | length > 0)
      # The error of the last try: its first line that holds text, without colour codes, and cut to 300 characters.
      | ($failed[0].results // [] | last | .error.message // .errors[0].message // ""
         | gsub("\u001b\\[[0-9;]*[A-Za-z]"; "") | [splits("\n") | select(test("\\S"))] | first // "no error message"
         | gsub("^\\s+|\\s+$"; "") | .[0:300]) as $error
      | "- **\(.title | text)** (\("\(.file):\(.line)" | text), at \([$failed[].projectName] | join(" and ") | text) width): \($error | text)" ]
    # At most 50, so that a preview that fails every test of a large suite cannot make the comment too long to post.
    | .[0:50] + (if length > 50 then ["- and \(length - 50) more, which the test results name"] else [] end)
    | join("\n")' "$report" 2>/dev/null); then
  echo "Playwright's report, $report, could not be read, so the failed tests are not named here. The job's log names them."
elif [ -z "$failed" ]; then
  echo "Playwright's report names no failed test, so the job's log says what failed."
else
  echo "Failed tests, each with its first error line:"
  echo
  echo "$failed"
fi
