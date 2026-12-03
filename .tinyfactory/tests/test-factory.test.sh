#!/usr/bin/env bash
# Tests for test-factory.sh: each scenario makes a repo with test files of its own, so the runner never runs itself.
. "$(dirname "$0")/helpers.sh"

# repo_with <file> <bash>...: a repo whose .tinyfactory/tests/ holds these files.
repo_with() {
  git init -q -b main .
  mkdir -p .tinyfactory/tests .tinyfactory/scripts
  while [ $# -gt 0 ]; do
    printf '#!/usr/bin/env bash\n%s\n' "$2" > ".tinyfactory/tests/$1"
    shift 2
  done
  git add .
}

scenario "passes and prints how many tests ran, in how many files"
repo_with one.test.sh 'echo "ok - 2 scenarios passed"' two.test.sh 'echo "ok - 1 scenarios passed"'
run "$scripts/test-factory.sh"
expect_status 0
expect_output "factory tests ok: 3 passed in 2 files"

scenario "counts the scenarios of a test file that sources helpers.sh, which prints one line for them"
repo_with one.test.sh ". '$root/.tinyfactory/tests/helpers.sh'; scenario first; scenario second"
run "$scripts/test-factory.sh"
expect_status 0
expect_output "factory tests ok: 2 passed in 1 files"

scenario "fails on a failing test, naming its file and the test, and still runs the other files"
repo_with one.test.sh 'echo "not ok - lets TASTE.md through"; echo "    expected exit 1, got 0"; exit 1' \
  two.test.sh 'echo "not ok - another"; exit 1'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "FAILED .tinyfactory/tests/one.test.sh: lets TASTE.md through"
expect_output "    expected exit 1, got 0"
expect_output "FAILED .tinyfactory/tests/two.test.sh: another"
expect_no_output "factory tests ok"

scenario "fails on a failing test even when its file exits 0"
repo_with one.test.sh 'echo "not ok - lets TASTE.md through"'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "FAILED .tinyfactory/tests/one.test.sh: lets TASTE.md through"

scenario "fails on a test file that stopped before finishing: its tests did not pass"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"; echo "no such command" >&2; exit 127'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "FAILED .tinyfactory/tests/one.test.sh: it stopped with exit 127 before finishing"
expect_output "no such command"
expect_no_output "factory tests ok"

scenario "fails on a test file that ran no test"
repo_with one.test.sh 'exit 0'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "FAILED .tinyfactory/tests/one.test.sh: it ran no test"

scenario "does not run a file in the folder that is not a test, such as the helper"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"' helpers.sh 'echo "not ok - the helper was run as a test"'
run "$scripts/test-factory.sh"
expect_status 0
expect_output "factory tests ok: 1 passed in 1 files"

scenario "does not lint: a script that does not parse fails no test"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"'
printf '#!/usr/bin/env bash\nif true; then\n' > .tinyfactory/scripts/broken.sh
git add .
run "$scripts/test-factory.sh"
expect_status 0
expect_output "factory tests ok: 1 passed in 1 files"

scenario "runs the tests with original-awk as their awk on a machine that has it"
repo_with one.test.sh 'awk "ok - 1 scenarios passed"'
stub original-awk 'echo "$1"'
run "$scripts/test-factory.sh"
expect_status 0
expect_call "original-awk ok - 1 scenarios passed"
expect_output "factory tests ok: 1 passed in 1 files"

scenario "runs the tests with the machine's awk on a machine without original-awk"
# shellcheck disable=SC2016
repo_with one.test.sh 'awk "BEGIN { print \"ok - 1 scenarios passed\" }"'
# Without the folder of blocked commands, which holds original-awk on a machine that has it.
PATH="$T/bin:$_base/tools" run "$scripts/test-factory.sh"
expect_status 0
expect_output "factory tests ok: 1 passed in 1 files"

scenario "stops with a message when original-awk cannot be put before the machine's awk, and leaves nothing behind"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"'
stub original-awk 'exit 0'
stub ln 'exit 1'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "test-factory.sh could not put original-awk before the machine's awk with ln, so no test was run."
expect_no_output "factory tests ok"
[ -z "$(ls -A "$TMPDIR")" ] || fail "expected an empty temporary folder, found: $(ls -A "$TMPDIR")"

scenario "stops with a message outside a git repository: that is not a folder with no test in it"
mkdir -p .tinyfactory/tests
printf '#!/usr/bin/env bash\necho "ok - 1 scenarios passed"\n' > .tinyfactory/tests/one.test.sh
# The ceiling keeps git from finding a repository above the scenario, wherever TMPDIR points.
run env GIT_CEILING_DIRECTORIES="$T" "$scripts/test-factory.sh"
expect_status 1
expect_output "test-factory.sh must be run inside a git repository"
expect_output "no test was run"
expect_no_output "factory tests ok"

scenario "runs the files at the same time: each of two waits for the other to have started"
# shellcheck disable=SC2016
meet='touch "$MEET/$1"; for _ in $(seq 100); do [ -e "$MEET/$2" ] && echo "ok - 1 scenarios passed" && exit 0; sleep 0.1; done; echo "not ok - the other file never started"'
repo_with one.test.sh "set -- one two; $meet" two.test.sh "set -- two one; $meet"
mkdir "$T/meet"
stub getconf 'echo 2'
MEET="$T/meet" run "$scripts/test-factory.sh"
expect_status 0
expect_output "factory tests ok: 2 passed in 2 files"

scenario "runs as many files at once as the machine has processors: with one, a file never sees another running"
# Marks itself before it looks, so files started together always see each other.
# shellcheck disable=SC2016
alone='touch "$MEET/$$"; sleep 0.3; [ "$(ls "$MEET")" = "$$" ] || echo "not ok - another file was running"; rm "$MEET/$$"; echo "ok - 1 scenarios passed"'
repo_with one.test.sh "$alone" two.test.sh "$alone" three.test.sh "$alone"
mkdir "$T/meet"
stub getconf 'echo 1'
MEET="$T/meet" run "$scripts/test-factory.sh"
expect_status 0
expect_call "getconf _NPROCESSORS_ONLN"
expect_output "factory tests ok: 3 passed in 3 files"

scenario "prints each file's output whole, in the order the files are listed, whichever finishes first"
repo_with a.test.sh 'sleep 1; echo "not ok - slow"; echo "    slow detail"' b.test.sh 'echo "not ok - quick"; echo "    quick detail"'
stub getconf 'echo 2'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "FAILED .tinyfactory/tests/a.test.sh: slow
    slow detail
FAILED .tinyfactory/tests/b.test.sh: quick
    quick detail"

scenario "prints each file's result to standard error as it finishes: a slow file sees a quick one's result"
# shellcheck disable=SC2016
slow='for _ in $(seq 100); do grep -q "^FAILED .tinyfactory/tests/b.test.sh$" "$PROGRESS" && echo "ok - 1 scenarios passed" && exit 0; sleep 0.1; done; echo "not ok - no result of the quick file while this one ran"'
repo_with a.test.sh "$slow" b.test.sh 'echo "not ok - quick"' c.test.sh 'echo "ok - 1 scenarios passed"; exit 3' d.test.sh 'exit 0'
stub getconf 'echo 4'
status=0
PROGRESS="$T/progress" "$scripts/test-factory.sh" > "$T/report" 2> "$T/progress" || status=$?
expect_status 1
[ "$(sort "$T/progress")" = "FAILED .tinyfactory/tests/b.test.sh
FAILED .tinyfactory/tests/c.test.sh
FAILED .tinyfactory/tests/d.test.sh
ok .tinyfactory/tests/a.test.sh" ] || fail "expected one line for each file on standard error, got: $(cat "$T/progress")"
[ "$(grep -c '.tinyfactory/tests/' "$T/report")" = 3 ] || fail "expected the report to name only the three failed files, once each, got: $(cat "$T/report")"

scenario "leaves nothing behind, passing or failing"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"' two.test.sh 'echo "not ok - second"'
run "$scripts/test-factory.sh"
expect_status 1
[ -z "$(ls -A "$TMPDIR")" ] || fail "expected an empty temporary folder, found: $(ls -A "$TMPDIR")"

scenario "stops with a message when the processors cannot be counted"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"'
stub getconf 'exit 1'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "could not read how many processors the machine has"
expect_no_output "factory tests ok"
[ -z "$(ls -A "$TMPDIR")" ] || fail "expected an empty temporary folder, found: $(ls -A "$TMPDIR")"

scenario "stops with a message when it cannot make a folder for the output"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"'
stub mktemp 'exit 1'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "could not make a folder for the test files' output"
expect_no_output "factory tests ok"

scenario "stops with a message when the files cannot be run, and leaves nothing behind"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"'
stub xargs 'exit 127'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "could not run the test files with xargs"
expect_no_output "factory tests ok"
[ -z "$(ls -A "$TMPDIR")" ] || fail "expected an empty temporary folder, found: $(ls -A "$TMPDIR")"

scenario "fails a file whose output was never written: its tests did not pass"
repo_with one.test.sh 'echo "ok - 1 scenarios passed"' two.test.sh 'echo "ok - 1 scenarios passed"'
# Runs only the first file, as an xargs that lost one would.
stub xargs 'read -r number file; shift 6; bash -c "$1" "$2" "$number" "$file"'
run "$scripts/test-factory.sh"
expect_status 1
expect_output "FAILED .tinyfactory/tests/two.test.sh: test-factory.sh could not read what it printed"
expect_no_output "factory tests ok"

# changed <path>...: a repo of scripts and their test files, then a commit that changes these paths; $T/ran is
# where each test file that runs leaves its name, and `ran` prints those names on one line.
changed() {
  local script path
  git init -q -b main .
  mkdir -p .tinyfactory/tests .tinyfactory/scripts .tinyfactory/workflows .tinyfactory/decisions .claude/skills/retro "$T/ran"
  echo "# the stubs" > .tinyfactory/tests/helpers.sh
  echo "on: push" > .tinyfactory/workflows/ci.yml
  echo "# Retro" > .claude/skills/retro/SKILL.md
  echo 'echo shipping' > .tinyfactory/scripts/shipping.sh
  # shellcheck disable=SC2016
  {
    echo '. "$(dirname "$0")/shipping.sh"' > .tinyfactory/scripts/ship.sh
    echo '  "$script_dir/ship.sh" "$pr"' > .tinyfactory/scripts/approve-merge.sh
    echo '# Waits as ship.sh waits.' > .tinyfactory/scripts/watch.sh
    echo 'echo again' > .tinyfactory/scripts/re-ship.sh
    echo 'grep -q lesson "$root/.claude/skills/retro/SKILL.md"' > .tinyfactory/scripts/retro-lesson.sh
    echo 'echo each file' > .tinyfactory/scripts/test-factory.sh
    for script in shipping ship approve-merge watch re-ship retro-lesson test-factory; do
      printf '. "$(dirname "$0")/helpers.sh"\n: "$scripts/%s.sh"\ntouch "$RAN/%s"\necho "ok - 1 scenarios passed"\n' "$script" "$script" \
        > ".tinyfactory/tests/$script.test.sh"
    done
  }
  git add .
  git commit -q -m "main"
  for path in "$@"; do
    mkdir -p "$(dirname "$path")"
    echo "# changed" >> "$path"
  done
  git add .
  git commit -q --allow-empty -m "the change"
}
ran() { ls "$T/ran" | paste -sd ' ' -; }
expect_ran() {
  expect_status 0
  [ "$(ran)" = "$1" ] || fail "expected the test files of \"$1\" to run, and these ran: \"$(ran)\""
}

scenario "given main's commit, a change to a script nothing else runs starts its own test file alone"
changed .tinyfactory/scripts/watch.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "watch"
expect_output "The change since HEAD^ can affect 1 of the 7 test files, and only those run."
expect_output "factory tests ok: 1 passed in 1 files"

scenario "a change to shipping.sh starts the test files of the script that sources it and of the script that runs that one"
changed .tinyfactory/scripts/shipping.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge ship shipping"

scenario "a script is found by its whole name, outside comments: ship.sh is not re-ship.sh, and watch.sh only writes of it"
changed .tinyfactory/scripts/ship.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge ship"

scenario "a changed script starts the test file named after it, also when that file does not name the script"
changed
printf 'touch "$RAN/watch"\necho "ok - 1 scenarios passed"\n' > .tinyfactory/tests/watch.test.sh
git commit -q -a -m "a test that names nothing"
echo "# changed" >> .tinyfactory/scripts/watch.sh
git commit -q -a -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "watch"

scenario "a change to helpers.sh starts every test file, since each sources it"
changed .tinyfactory/tests/helpers.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
expect_output "factory tests ok: 7 passed in 7 files"

scenario "a change to test-factory.sh starts every test file"
changed .tinyfactory/scripts/test-factory.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"

scenario "a change to a workflow starts every test file"
changed .tinyfactory/workflows/ci.yml
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"

scenario "a change to the root's pnpm-workspace.yaml, or under .github/, starts every test file"
changed pnpm-workspace.yaml
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
rm "$T/ran"/*
echo "# changed" > .github-file && mkdir -p .github/actions/setup && mv .github-file .github/actions/setup/action.yml
git add . && git commit -q -m "a shared action"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"

# package_json <test script>: adds to the repo of `changed` a root package.json with this test script, a test file that
# reads it and one that only writes of it, and makes that main.
package_json() {
  echo "{\"scripts\":{\"test\":$1}}" > package.json
  # shellcheck disable=SC2016
  {
    # The path is put in by %s, so this file is not itself one that reads the root's package.json.
    printf 'jq -r .scripts.lint "$root/%s" > /dev/null\ntouch "$RAN/reads-package"\necho "ok - 1 scenarios passed"\n' package.json > .tinyfactory/tests/reads-package.test.sh
    printf '# Not "$root/%s".\necho "{}" > package.json\ntouch "$RAN/own-package"\necho "ok - 1 scenarios passed"\n' package.json > .tinyfactory/tests/own-package.test.sh
  }
  git add .
  git commit -q -m "main with a package.json"
}

scenario "a change to the root's package.json that keeps its test script starts only the test file that reads it"
changed
package_json '".tinyfactory/scripts/test-factory.sh && pnpm -r test"'
echo '{"scripts":{"test":".tinyfactory/scripts/test-factory.sh && pnpm -r test","benchmark":"pnpm --filter web benchmark"}}' > package.json
git commit -q -a -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "reads-package"
expect_output "The change since HEAD^ can affect 1 of the 9 test files, and only those run."

scenario "a change to the test script of the root's package.json starts every test file"
changed
package_json '".tinyfactory/scripts/test-factory.sh && pnpm -r test"'
echo '{"scripts":{"test":"pnpm -r test"}}' > package.json
git commit -q -a -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge own-package re-ship reads-package retro-lesson ship shipping test-factory watch"

scenario "a root package.json that main does not hold, or the working tree no longer holds, starts every test file"
changed package.json
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
rm "$T/ran"/*
git rm -q package.json
git commit -q -m "no package.json"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"

scenario "a root package.json that is not JSON, on main and in the change, starts every test file: its test script cannot be read"
changed
package_json '"pnpm -r test'
echo '{"scripts":' > package.json
git commit -q -a -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge own-package re-ship reads-package retro-lesson ship shipping test-factory watch"

scenario "runs every test file, and says so, when the files that read the root's package.json cannot be searched for"
changed
package_json '"pnpm -r test"'
echo '{"scripts":{"test":"pnpm -r test","benchmark":"pnpm --filter web benchmark"}}' > package.json
git commit -q -a -m "the change"
git=$(command -v git)
stub git "case \" \$* \" in *' grep '*) exit 2 ;; *) exec \"$git\" \"\$@\" ;; esac"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge own-package re-ship reads-package retro-lesson ship shipping test-factory watch"
expect_output "so every test file runs."

scenario "a change to pnpm-lock.yaml starts no test file: no shell test installs a package"
changed pnpm-lock.yaml
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran ""

scenario "a changed test file runs, and so does one more for each other changed script"
changed .tinyfactory/tests/re-ship.test.sh .tinyfactory/scripts/watch.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "re-ship watch"

scenario "a changed document of the factory's starts the test file of the script that reads it"
changed .claude/skills/retro/SKILL.md
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "retro-lesson"

scenario "a changed file outside .tinyfactory/ and .claude/ starts no test file, also when a shell file names it: a test names a product file as a fixture"
changed
# shellcheck disable=SC2016
echo 'cat GLOSSARY.md "$root/apps/web/src/index.ts" "$root/product/SKILL.md"' >> .tinyfactory/scripts/watch.sh
git commit -q -a -m "a script that names product files"
mkdir -p apps/web/src product
echo "# changed" | tee GLOSSARY.md apps/web/src/index.ts product/SKILL.md > /dev/null
git add .
git commit -q -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran ""
expect_output "The change since HEAD^ can affect 0 of the 7 test files, and only those run."

scenario "a change to a product file and to a script starts the script's test files alone"
changed
# shellcheck disable=SC2016
echo 'cat "$root/GLOSSARY.md"' >> .tinyfactory/scripts/watch.sh
git commit -q -a -m "a script that names a product file"
echo "# changed" | tee GLOSSARY.md >> .tinyfactory/scripts/re-ship.sh
git add .
git commit -q -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "re-ship"

scenario "a change no shell file names starts no test file, and passes"
changed .tinyfactory/decisions/429.md apps/web/page.tsx
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran ""
expect_output "The change since HEAD^ can affect 0 of the 7 test files, and only those run."
expect_output "factory tests ok: 0 passed in 0 files"

scenario "a changed script with a letter outside ASCII in its name is read as it is, and starts its test file"
changed
echo 'echo deployed' > ".tinyfactory/scripts/déploy.sh"
printf 'touch "$RAN/déploy"\necho "ok - 1 scenarios passed"\n' > ".tinyfactory/tests/déploy.test.sh"
git add .
git commit -q -m "a script"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "déploy"

scenario "a script with a letter outside ASCII in its name that sources the changed file starts its test file"
changed
# shellcheck disable=SC2016
{
  echo '. "$(dirname "$0")/shipping.sh"' > ".tinyfactory/scripts/déploy.sh"
  printf ': "$scripts/déploy.sh"\ntouch "$RAN/déploy"\necho "ok - 1 scenarios passed"\n' > ".tinyfactory/tests/déploy.test.sh"
}
git add .
git commit -q -m "a script"
echo "# changed" >> .tinyfactory/scripts/shipping.sh
git commit -q -a -m "the change"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge déploy ship shipping"

scenario "with no commit, only the test files that the commits since the branch left origin/main can affect run"
changed .tinyfactory/scripts/watch.sh
git update-ref refs/remotes/origin/main HEAD^
RAN="$T/ran" run "$scripts/test-factory.sh"
expect_ran "watch"
expect_output "can affect 1 of the 7 test files, and only those run."

scenario "with no commit, the commit compared with is where the branch left origin/main, not where origin/main is now"
changed .tinyfactory/scripts/watch.sh
git branch -q later HEAD^
git checkout -q later
echo "# changed on main" >> .tinyfactory/scripts/re-ship.sh
git commit -q -a -m "main moved on"
git update-ref refs/remotes/origin/main HEAD
git checkout -q main
RAN="$T/ran" run "$scripts/test-factory.sh"
expect_ran "watch"

scenario "with no commit, a file changed in the working tree counts, staged or not, beside the committed ones"
changed .tinyfactory/scripts/watch.sh
git update-ref refs/remotes/origin/main HEAD^
echo "# changed" >> .tinyfactory/scripts/re-ship.sh
echo "# changed" >> .claude/skills/retro/SKILL.md
git add .claude/skills/retro/SKILL.md
RAN="$T/ran" run "$scripts/test-factory.sh"
expect_ran "re-ship retro-lesson watch"

scenario "with no commit, a new file that git does not yet track counts"
changed
# shellcheck disable=SC2016
echo 'cat "$root/.tinyfactory/notes.md"' >> .tinyfactory/scripts/watch.sh
git commit -q -a -m "a script that reads a file"
git update-ref refs/remotes/origin/main HEAD
echo "# Notes" > .tinyfactory/notes.md
RAN="$T/ran" run "$scripts/test-factory.sh"
expect_ran "watch"

scenario "with no commit and nothing changed since origin/main, every test file runs, and it says so: that is a test of main"
changed .tinyfactory/scripts/watch.sh
git update-ref refs/remotes/origin/main HEAD
RAN="$T/ran" run "$scripts/test-factory.sh"
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
expect_output "Nothing has changed since origin/main, so every test file runs."

scenario "with no commit and no origin/main, every test file runs, and it says so"
changed .tinyfactory/scripts/watch.sh
RAN="$T/ran" run "$scripts/test-factory.sh"
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
expect_output "found no commit that this branch shares with origin/main, so every test file runs."
expect_no_output "can affect"

scenario "runs every test file, and says so, when the files git does not track cannot be listed"
changed .tinyfactory/scripts/watch.sh
git=$(command -v git)
stub git "case \" \$* \" in *' --others '*) exit 2 ;; *) exec \"$git\" \"\$@\" ;; esac"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
expect_output "so every test file runs."

scenario "runs every test file, and says so, when the changed files cannot be read"
changed .tinyfactory/scripts/watch.sh
RAN="$T/ran" run "$scripts/test-factory.sh" 0000000000000000000000000000000000000000
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
expect_output "could not work out which test files the change since 0000000000000000000000000000000000000000 can affect, so every test file runs."

scenario "runs every test file, and says so, when the shell files cannot be searched"
changed .tinyfactory/scripts/watch.sh
git=$(command -v git)
stub git "case \" \$* \" in *' grep '*) exit 2 ;; *) exec \"$git\" \"\$@\" ;; esac"
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^
expect_ran "approve-merge re-ship retro-lesson ship shipping test-factory watch"
expect_output "so every test file runs."

# shard_repo <n>: a repo whose n test files each mark that they ran, and a change to a workflow, which runs them all.
shard_repo() {
  local i
  git init -q -b main .
  mkdir -p .tinyfactory/tests .tinyfactory/workflows "$T/ran"
  echo "on: push" > .tinyfactory/workflows/ci.yml
  for i in $(seq -w 1 "$1"); do
    # shellcheck disable=SC2016
    printf '#!/usr/bin/env bash\ntouch "$RAN/%s"\necho "ok - 1 scenarios passed"\n' "$i" > ".tinyfactory/tests/$i.test.sh"
  done
  git add . && git commit -q -m main
  echo "on: pull_request" > .tinyfactory/workflows/ci.yml
  git add . && git commit -q -m "the change"
}
# shards_of <commit>: what --shards prints on standard output alone, which ci.yml writes to the step's outputs.
shards_of() { run bash -c '"$0" "$1" --shards 2>/dev/null' "$scripts/test-factory.sh" "$1"; }

scenario "20 test files to run make four shards, and only the answer reaches standard output"
shard_repo 20
shards_of HEAD^
expect_status 0
[ "$out" = $'shards=[1,2,3,4]\nfiles=20' ] || fail "expected four shards of 20 files and nothing else on standard output"
[ -z "$(ls "$T/ran")" ] || fail "expected --shards to run no test file, and these ran: $(ls "$T/ran" | paste -sd ' ' -)"

scenario "19 test files to run make one shard: a job costs its own setup"
shard_repo 19
shards_of HEAD^
expect_status 0
[ "$out" = $'shards=[1]\nfiles=19' ] || fail "expected one shard of 19 files"

scenario "a change no test file can be affected by makes one shard of no files"
changed apps/web/page.tsx
shards_of HEAD^
expect_status 0
[ "$out" = $'shards=[1]\nfiles=0' ] || fail "expected one shard of no files"

scenario "the four shards together run every chosen file once, a quarter each"
shard_repo 22
for shard in 1 2 3 4; do
  mkdir "$T/ran-$shard"
  RAN="$T/ran-$shard" run "$scripts/test-factory.sh" HEAD^ --shard "$shard/4"
  expect_status 0
  expect_output "Shard $shard of 4 runs $(ls "$T/ran-$shard" | wc -l | tr -d ' ') of those 22 files."
  [ "$(ls "$T/ran-$shard" | wc -l | tr -d ' ')" -ge 5 ] || fail "expected shard $shard to run 5 or 6 of the 22 files"
done
all=$(ls "$T"/ran-1 "$T"/ran-2 "$T"/ran-3 "$T"/ran-4 | grep -E '^[0-9]+$' | sort)
[ "$all" = "$(seq -w 1 22)" ] || fail "expected the four shards to run each of the 22 files once, and they ran: $(paste -sd ' ' - <<<"$all")"

scenario "the shards split only the files the change can affect"
changed .tinyfactory/scripts/watch.sh
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^ --shard 1/4
expect_ran "watch"
for shard in 2 3 4; do
  RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^ --shard "$shard/4"
  expect_output "Shard $shard of 4 runs 0 of those 1 files."
  expect_output "factory tests ok: 0 passed in 0 files"
done
expect_ran "watch"

scenario "a failed file fails its shard and is named, and the other shards pass"
repo_with a.test.sh 'echo "ok - 1 scenarios passed"' b.test.sh 'echo "not ok - lets TASTE.md through"; exit 1'
git commit -q -m main
run "$scripts/test-factory.sh" "" --shard 2/2
expect_status 1
expect_output "FAILED .tinyfactory/tests/b.test.sh: lets TASTE.md through"
run "$scripts/test-factory.sh" "" --shard 1/2
expect_status 0
expect_output "factory tests ok: 1 passed in 1 files"

scenario "stops with its usage, running nothing, for a shard that is not one of those it names, or an unknown option"
shard_repo 2
for arguments in "--shard 5/4" "--shard 0/4" "--shard 1" "--shard" "--shards-of 4"; do
  # shellcheck disable=SC2086
  RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^ $arguments
  expect_status 1
  expect_output "Usage: test-factory.sh [<commit-of-main> [--shards | --shard <k>/<n>]]"
done
[ -z "$(ls "$T/ran")" ] || fail "expected no test file to run"

scenario "stops with a message, running nothing, when its shard cannot be taken from the files"
shard_repo 2
stub awk 'exit 2'
RAN="$T/ran" run "$scripts/test-factory.sh" HEAD^ --shard 1/2
expect_status 1
expect_output "could not take shard 1 of 2 from the test files with awk, so no test was run."
[ -z "$(ls "$T/ran")" ] || fail "expected no test file to run"

job() { awk -v job="  $1:" '$0 == job { on = 1; next } /^  [a-z0-9-]+:$/ { on = 0 } on' "$root/.tinyfactory/workflows/ci.yml"; }

scenario "ci.yml runs as many shards as --shards says, each of all of them, and records which main passed only once every shard has"
job factory-shards | grep -qxF '        run: .tinyfactory/scripts/test-factory.sh HEAD^1 --shards >> "$GITHUB_OUTPUT"' \
  || fail "expected factory-shards to write test-factory.sh's shards, compared with main's commit, to its outputs"
job factory-tests | grep -qxF '        shard: ${{ fromJSON(needs.factory-shards.outputs.shards) }}' \
  || fail "expected factory-tests to make a job of each shard factory-shards chose"
job factory-tests | grep -qxF '      fail-fast: false' || fail "expected a failed shard to stop no other shard"
job factory-tests | grep -qxF '          SHARD: ${{ matrix.shard }}/${{ strategy.job-total }}' \
  && job factory-tests | grep -qxF '        run: .tinyfactory/scripts/test-factory.sh HEAD^1 --shard "$SHARD"' \
  || fail "expected each job of factory-tests to run its shard of as many as the matrix has"
job tested-with-main | grep -qxF '    needs: [checks, factory-tests]' || fail "expected the record to wait for checks and every shard"
! job checks | grep -qF 'test-factory.sh' || fail "expected checks to leave the factory's tests to factory-tests"
! job checks | grep -qF 'tested-with-main' || fail "expected the record of which main passed to come only from tested-with-main"
