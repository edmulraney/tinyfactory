#!/usr/bin/env bash
# Checks that every acceptance criterion of a ticket has a test, and each key behaviour a browser test.
# Usage: check-acceptance.sh <issue-number>
set -euo pipefail

issue="$1"
dir="apps/web/e2e/acceptance"
src="apps/web/src"
# Read on a line of its own: piped into the filters below, a failed read would pass as "no acceptance criteria".
body=$(gh issue view "$issue" --json body --jq '.body // ""') \
  || { echo "Could not read issue #$issue from GitHub, so its acceptance criteria were not checked. Run this check again." >&2; exit 1; }
section=$(tr -d '\r' <<<"$body" | awk '$0 == "## Acceptance criteria" {on = 1; next} /^## / {on = 0} on')
criteria=$(grep -oE 'AC[0-9]+' <<<"$section" | sort -u || true)
# A key behaviour is listed under its own heading inside the criteria (decisions T924b).
key=$(awk '$0 == "### Key behaviours" {on = 1; next} /^### / {on = 0} on' <<<"$section" | grep -oE 'AC[0-9]+' | sort -u || true)

[ -n "$criteria" ] || { echo "Issue #$issue has no acceptance criteria to check."; exit 0; }

specs=()
if [ -d "$dir" ]; then
  while IFS= read -r file; do specs+=("$file"); done < <(find "$dir" -maxdepth 1 -name "$issue-*.spec.ts" | sort)
fi
units=()
if [ -d "$src" ]; then
  # A Vitest test names its ticket in its title (decisions T924b); grep answers 1 for no match and 2 for a failure.
  found=$(grep -rlE "[\"'\`]#$issue AC[0-9]+:" "$src" --include='*.test.ts' --include='*.test.tsx') || [ "$?" -eq 1 ] \
    || { echo "Could not search $src for the Vitest tests of #$issue, so its acceptance criteria were not checked." >&2; exit 1; }
  while IFS= read -r file; do [ -z "$file" ] || units+=("$file"); done < <(sort <<<"$found")
fi
files=(${specs[@]+"${specs[@]}"} ${units[@]+"${units[@]}"})
named=$(printf '%s\n' ${files[@]+"${files[@]}"} | paste -sd, - | sed 's/,/, /g')
[ -n "$named" ] || named="no file"

missing=0
# The scan e2e/test.ts adds is what proves a page accessible.
for spec in ${specs[@]+"${specs[@]}"}; do
  if ! grep -qE "from [\"']\.\./test[\"']" "$spec"; then
    echo "$spec must import test and expect from \"../test\", not from @playwright/test"
    missing=1
  fi
done
# Prints how each test titled with the criterion is declared in the given files, which hold no plain one.
declared_otherwise() {
  local title="$1"; shift
  [ "$#" -gt 0 ] || return 0
  grep -ohE "(test|it|describe)(\.[A-Za-z]+)*\([[:space:]]*[\"'\`]$title:" "$@" \
    | sed -E 's/\(.*/(…)/' | sort -u | paste -sd, - | sed 's/,/, /g' || true
}
for ac in $criteria; do
  is_key=false
  ! grep -qxF "$ac" <<<"$key" || is_key=true
  # Only a plain test(...) counts: `skip` and `fixme` never run, `fail` passes while the behaviour is broken, `only` silences
  # every other test, and `describe` is a group, no test. Vitest's it(...) is the same call as test(...).
  if [ "${#specs[@]}" -gt 0 ] && grep -qE "test\([[:space:]]*[\"'\`]$ac:" "${specs[@]}"; then
    continue
  fi
  other=$(declared_otherwise "$ac" ${specs[@]+"${specs[@]}"})
  if ! $is_key; then
    if [ "${#units[@]}" -gt 0 ] && grep -qE "(^|[^[:alnum:]_.])(test|it)\([[:space:]]*[\"'\`]#$issue $ac:" "${units[@]}"; then
      continue
    fi
    other=$(printf '%s\n' "$other" "$(declared_otherwise "#$issue $ac" ${units[@]+"${units[@]}"})" | grep -v '^$' | paste -sd, - | sed 's/,/, /g' || true)
  fi
  if [ -n "$other" ]; then
    echo "$ac has no test that counts in $named: its test is declared with $other, which does not prove it. Declare it with a plain test(…)."
  elif $is_key; then
    echo "$ac is a key behaviour, so its test runs in the browser: title a plain test(\"$ac: …\") in $dir/$issue-<slug>.spec.ts."
  else
    echo "No test titled \"$ac: …\" in $dir/$issue-<slug>.spec.ts, nor \"#$issue $ac: …\" in a Vitest test under $src; looked in $named."
  fi
  missing=1
done
for file in ${files[@]+"${files[@]}"}; do
  if skipped=$(grep -nE '\.(skip|skipIf|runIf|todo|fixme)\(' "$file"); then
    echo "$file must not skip anything: a skipped test never runs, so it proves no criterion. Remove:"
    sed 's/^/  /' <<<"$skipped"
    missing=1
  fi
done
[ "$missing" -eq 0 ] && echo "All acceptance criteria of #$issue have a test in $named."
exit "$missing"
