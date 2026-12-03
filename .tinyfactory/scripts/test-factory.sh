#!/usr/bin/env bash
# Runs the factory scripts' own tests, in .tinyfactory/tests/*.test.sh, as the first part of `pnpm test`.
# Usage: test-factory.sh [<commit-of-main> [--shards | --shard <k>/<n>]]   (from the repo root)
#        Only the test files that the change since that commit can affect run. With no commit,
#        the commit is where the branch left origin/main. Every file runs when that cannot be worked out.
#        --shards runs nothing and prints `shards=`, the JSON list of shards for ci.yml's matrix, and `files=`, how
#        many files run: four shards from 20 files, else one, as each job pays for its own setup.
#        --shard <k>/<n> runs the k-th of n shards of those files; the n shards hold each file once.
set -euo pipefail

usage="Usage: test-factory.sh [<commit-of-main> [--shards | --shard <k>/<n>]]"
given="${1:-}"
mode="${2:-}"
case "$mode" in
  "") ;;
  # Only the answer reaches standard output, which ci.yml writes to the step's outputs.
  --shards) exec 3>&1 1>&2 ;;
  --shard)
    if ! [[ "${3:-}" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] || [ "${BASH_REMATCH[1]}" -gt "${BASH_REMATCH[2]}" ]; then
      echo "$usage"
      exit 1
    fi
    shard=${BASH_REMATCH[1]}
    shards=${BASH_REMATCH[2]} ;;
  *) echo "$usage"; exit 1 ;;
esac
main=$given
[ -n "$given" ] || main=$(git merge-base origin/main HEAD 2>/dev/null) || main=""

# Every file is run even after one fails, so one push shows everything that is broken.
failed=0
passed=0
files=0
# Listed on a line of its own, so a failed listing is not taken for a folder with no test in it.
# Paths as they are: git would put one with a letter outside ASCII in quotes, and no such file could be run.
if ! tests=$(git -c core.quotePath=false ls-files '.tinyfactory/tests/*.test.sh'); then
  echo "test-factory.sh must be run inside a git repository: it could not list the test files with git ls-files, so no test was run."
  exit 1
fi

# affected: prints the test files that the change since $main can affect.
affected() {
  local names found before now boundary='A-Za-z0-9_-'
  # Files that run every test file, or folders a test reads whole: a change there runs every test file.
  if grep -qE '^(\.tinyfactory/workflows/|\.github/|\.tinyfactory/scripts/test-factory\.sh$|pnpm-workspace\.yaml$)' <<<"$changed"; then
    echo "$tests"
    return 0
  fi
  # The root's package.json runs every test file by its `test` script alone, also when that cannot be read.
  if grep -qxF 'package.json' <<<"$changed" && { ! before=$(git show "$main:package.json" 2>/dev/null | jq -c '.scripts.test' 2>/dev/null) \
    || ! now=$(jq -c '.scripts.test' package.json 2>/dev/null) || [ "$before" != "$now" ]; }; then
    echo "$tests"
    return 0
  fi
  # Each changed factory file's name, and the test file named after each changed script.
  names=$(sed -n -E '/^(\.tinyfactory|\.claude)\//s|.*/||p' <<<"$changed"; sed -n -E 's|^\.tinyfactory/scripts/(.*)\.sh$|\1.test.sh|p' <<<"$changed")
  # The root's package.json by the shell files that read it, outside a comment.
  if grep -qxF 'package.json' <<<"$changed"; then
    found=$(git -c core.quotePath=false grep -l -E -e '^[[:space:]]*([^#[:space:]].*)?\$root/package\.json' -- '*.sh') || [ $? -eq 1 ] || return 1
    names+=$'\n'$(sed -E 's|.*/||' <<<"$found")
  fi
  while :; do
    names=$(sort -u <<<"$names" | sed '/^$/d')
    [ -n "$names" ] || return 0
    # Only what a pattern reads as more than itself is escaped: a letter outside ASCII stays whole (decisions H632a).
    names_pattern="($(sed -E 's/[][(){}.*+?^$|\]/\\&/g' <<<"$names" | paste -sd '|' -))"
    # The shell files that hold one of the names as a whole word, on a line that is not a comment.
    found=$(git -c core.quotePath=false grep -l -E -e "^[[:space:]]*([^#[:space:]].*[^$boundary]|[^#[:space:]$boundary])?$names_pattern(\$|[^$boundary])" -- '*.sh') \
      || [ $? -eq 1 ] || return 1
    found=$(sed -E 's|.*/||' <<<"$found"$'\n'"$names" | sort -u | sed '/^$/d')
    [ "$found" != "$names" ] || break
    names=$found
  done
  grep -E "^\.tinyfactory/tests/$names_pattern\$" <<<"$tests" || true
}
if [ -z "$main" ]; then
  echo "test-factory.sh found no commit that this branch shares with origin/main, so every test file runs."
# Read as checks-needed.sh reads them, with what the working tree holds uncommitted.
elif ! changed=$(git -c core.quotePath=false diff --name-only --no-renames "$main" \
  && git -c core.quotePath=false ls-files --others --exclude-standard); then
  echo "test-factory.sh could not work out which test files the change since $main can affect, so every test file runs."
elif [ -z "$given" ] && [ -z "$changed" ]; then
  # A run on main itself is a test of main, which would otherwise test nothing.
  echo "Nothing has changed since origin/main, so every test file runs."
elif chosen=$(affected); then
  echo "The change since $main can affect $(grep -c . <<<"$chosen" || true) of the $(grep -c . <<<"$tests" || true) test files, and only those run."
  tests=$chosen
else
  echo "test-factory.sh could not work out which test files the change since $main can affect, so every test file runs."
fi
count=$(grep -c . <<<"$tests" || true)
if [ "$mode" = --shards ]; then
  if [ "$count" -lt 20 ]; then echo "shards=[1]" >&3; else echo "shards=[1,2,3,4]" >&3; fi
  echo "files=$count" >&3
  exit 0
fi
if [ "$mode" = --shard ]; then
  if ! tests=$(awk -v shard="$shard" -v shards="$shards" 'NF && i++ % shards == shard - 1' <<<"$tests"); then
    echo "test-factory.sh could not take shard $shard of $shards from the test files with awk, so no test was run."
    exit 1
  fi
  echo "Shard $shard of $shards runs $(grep -c . <<<"$tests" || true) of those $count files."
fi

# As many files at once as the machine has processors, each writing to a file of its own.
if ! processors=$(getconf _NPROCESSORS_ONLN); then
  echo "test-factory.sh could not read how many processors the machine has with getconf, so no test was run."
  exit 1
fi
if ! results=$(mktemp -d); then
  echo "test-factory.sh could not make a folder for the test files' output with mktemp, so no test was run."
  exit 1
fi
trap 'rm -rf "$results"' EXIT
# The awk a Mac ships, under Ubuntu's name, is the tests' awk where the machine has it, so a test that needs GNU awk
# fails here and not only on a Mac (decisions H926). This script's own awk stays the machine's.
tests_path=$PATH
if mac_awk=$(command -v original-awk); then
  if ! ln -s "$mac_awk" "$results/awk"; then
    echo "test-factory.sh could not put original-awk before the machine's awk with ln, so no test was run."
    exit 1
  fi
  tests_path="$results:$PATH"
fi
number=0
numbered=""
for file in $tests; do
  number=$((number + 1))
  numbered+="$number $file"$'\n'
done
# Each file's result goes to standard error as it finishes, so a run that is cut off names what failed.
# shellcheck disable=SC2016
if [ -n "$numbered" ] && ! printf '%s' "$numbered" | PATH="$tests_path" xargs -P "$processors" -n 2 \
  bash -c 'status=0; bash "$2" > "$0/$1.report" 2>&1 || status=$?; echo "$status" > "$0/$1.status"
    if [ "$status" -eq 0 ] && grep -qE "^ok - [0-9]+ scenarios passed$" "$0/$1.report" && ! grep -q "^not ok - " "$0/$1.report"; then
      echo "ok $2" >&2; else echo "FAILED $2" >&2; fi' "$results"; then
  echo "test-factory.sh could not run the test files with xargs, so their tests are not counted as passed."
  exit 1
fi
# Read back in the order listed, so a failure reads as it did when the files ran in turn.
number=0
for file in $tests; do
  number=$((number + 1))
  files=$((files + 1))
  if ! status=$(cat "$results/$number.status") || ! report=$(cat "$results/$number.report"); then
    echo "FAILED $file: test-factory.sh could not read what it printed, so its tests are not counted as passed."
    failed=1
    continue
  fi
  # helpers.sh prints one line for a file whose scenarios all passed, with their count.
  ran=$(sed -n -E 's/^ok - ([0-9]+) scenarios passed$/\1/p' <<<"$report" | awk '{ sum += $1 } END { print sum + 0 }')
  passed=$((passed + ran))
  if grep -q '^not ok - ' <<<"$report"; then
    sed "s|^not ok - |FAILED $file: |" <<<"$report"
    failed=1
  elif [ "$status" -ne 0 ]; then
    # The file itself broke: tests that never ran would read as tests that passed.
    printf 'FAILED %s: it stopped with exit %s before finishing:\n%s\n' "$file" "$status" "$report"
    failed=1
  elif [ "$ran" -eq 0 ]; then
    echo "FAILED $file: it ran no test"
    failed=1
  fi
done
[ "$failed" -eq 0 ] && echo "factory tests ok: $passed passed in $files files"
exit "$failed"
