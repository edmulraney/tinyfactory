#!/usr/bin/env bash
# Tests for check-inventory.sh: unowned files, a copied file naming its project, a workflow behind its install.
. "$(dirname "$0")/helpers.sh"

# $T/installer holds the install, ready to be pushed.
merged_not_installed() {
  git init -q --bare -b main "$T/origin"
  git clone -q "$T/origin" . 2>/dev/null
  git checkout -q -b main
  mkdir -p .claude/skills/bootstrap/templates .tinyfactory/workflows .github/workflows
  : > .claude/skills/bootstrap/templates/.gitkeep
  echo .tinyfactory/workflows > .claude/skills/bootstrap/manifest.txt
  echo old > .tinyfactory/workflows/ci.yml
  echo old > .github/workflows/ci.yml
  git add . && git commit -q -m "installed"
  echo new > .tinyfactory/workflows/ci.yml
  git commit -q -am "merge a workflow change"
  git push -q origin main
  git clone -q "$T/origin" "$T/installer"
  cp "$T/installer/.tinyfactory/workflows/ci.yml" "$T/installer/.github/workflows/ci.yml"
  git -C "$T/installer" commit -q -am "install it"
}
change_the_workflow() {
  git checkout -q -b change
  echo newer > .tinyfactory/workflows/ci.yml
  git commit -q -am "change the workflow again"
}
install_arrives='git -C "$T/installer" push -q origin main'
# GitHub's merge of the current branch with main as it is now, with no history, in $T/checkout.
checks_checkout() {
  local branch
  branch=$(git rev-parse --abbrev-ref HEAD)
  git checkout -q -b merged main
  git merge -q --no-ff -m "merge the pull request with main" "$branch"
  git push -q origin merged
  git clone -q --depth=1 --branch merged "file://$T/origin" "$T/checkout"
  cd "$T/checkout" || exit 1
}
change_something_else() {
  git checkout -q -b change
  echo ours > README.md
  git add . && git commit -q -m "change something else"
}
edited=".github/workflows/ci.yml was edited directly. Undo that and change .tinyfactory/workflows/ci.yml: the installer copies it in once that merges."
behind="this checkout is one install behind main, where .github/workflows/ci.yml now matches its source: nothing was edited"
stale=".github/workflows/ci.yml is an install behind main, where it now matches its source. Nothing was edited, but this run uses the workflow from before the install. Merge main into the branch and push, which starts a run with the workflow main holds: git fetch origin main && git merge origin/main"
in_ci="GITHUB_WORKFLOW_REF=owner/myapp/.github/workflows/ci.yml@refs/pull/7/merge"
in_another="GITHUB_WORKFLOW_REF=owner/myapp/.github/workflows/deploy.yml@refs/pull/7/merge"
already_differs=".tinyfactory/workflows/ci.yml on main already differs from .github/workflows/ci.yml, so a change on top of it could not be installed."
not_installed=".github/workflows/ci.yml is not what .tinyfactory/workflows/ci.yml says, on main as well as here: a merged change was not installed."

# It has no remote, so a run that reads main fails.
all_owned() {
  git init -q -b main .
  mkdir -p .claude/skills/bootstrap/templates .tinyfactory/scripts .tinyfactory/workflows .github/workflows docs
  printf '# What new projects receive\n\n.tinyfactory/scripts\n.tinyfactory/workflows\n' > .claude/skills/bootstrap/manifest.txt
  echo seed > .claude/skills/bootstrap/templates/TASTE.md
  echo ours > TASTE.md
  echo ours > PURPOSE.md
  echo ours > README.md
  echo ours > LEARNINGS.md
  # A Markdown file below the root is not this check's business.
  echo ours > docs/guide.md
  echo ours > .tinyfactory/scripts/merge-group.sh
  echo same > .tinyfactory/workflows/ci.yml
  echo same > .github/workflows/ci.yml
  git add . && git commit -q -m "everything owned"
}

scenario "fails a file in .tinyfactory/ that the manifest does not list, and names it"
all_owned
echo plan > .tinyfactory/plan.md
# A folder whose name only starts like a listed one is not covered by it.
mkdir .tinyfactory/scripts-old
echo old > .tinyfactory/scripts-old/merge-group.sh
# A benchmark case is owned by name; a note beside it is not a case.
mkdir .tinyfactory/benchmark
echo '{}' > .tinyfactory/benchmark/7.json
echo note > .tinyfactory/benchmark/notes.md
git add .
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "These files have no owner."
expect_output ".tinyfactory/plan.md"
expect_output ".tinyfactory/benchmark/notes.md"
expect_no_output ".tinyfactory/benchmark/7.json"
expect_output ".tinyfactory/scripts-old/merge-group.sh"
expect_no_output ".tinyfactory/scripts/merge-group.sh"
expect_no_output ".tinyfactory/workflows/ci.yml"
expect_no_output "inventory ok"

scenario "fails a file in factory/, where the factory was, and a line naming a path into it, and names each"
all_owned
old=factory
mkdir "$old" && echo old > "$old/merge-group.sh"
printf 'run %s/scripts/merge-group.sh\n' "$old" > .tinyfactory/scripts/run.sh
printf 'x="${1:-%s/workflows/ci.yml}"\n' "$old" > .tinyfactory/scripts/default.sh
# A benchmark case names a path as its commit held it.
mkdir .tinyfactory/benchmark
printf '{"files": ["%s/scripts/merge-group.sh"]}\n' "$old" > .tinyfactory/benchmark/7.json
git add .
run "$scripts/check-inventory.sh"
expect_status 1
expect_no_output ".tinyfactory/benchmark/7.json"
expect_output "The factory is in .tinyfactory/, and these still use $old/"
expect_output "$old/merge-group.sh"
expect_output ".tinyfactory/scripts/run.sh:1:run $old/scripts/merge-group.sh"
expect_output ".tinyfactory/scripts/default.sh:1:"
expect_no_output "inventory ok"

scenario "passes a folder named factory inside the app, and a path into it, and a path into .tinyfactory/"
all_owned
mkdir -p apps/web/src/factory
echo 'export const user = 1;' > apps/web/src/factory/scripts.ts
printf 'import { user } from "./factory/scripts";\nrun .tinyfactory/scripts/merge-group.sh in tinyfactory/scripts\n' > apps/web/src/page.ts
git add .
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "inventory ok"

scenario "fails a Markdown file at the repo root that is not a seed, PURPOSE.md, README.md, LEARNINGS.md or SECURITY.md, and names it"
all_owned
echo notes > NOTES.md
echo ours > SECURITY.md
git add .
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "These files have no owner."
expect_output "NOTES.md"
expect_no_output "TASTE.md"
expect_no_output "PURPOSE.md"
expect_no_output "README.md"
expect_no_output "LEARNINGS.md"
expect_no_output "SECURITY.md"
expect_no_output "docs/guide.md"
expect_no_output "inventory ok"

# A project named Myapp, whose manifest lists one file and one folder under apps/.
copied_app_files() {
  all_owned
  printf 'apps/web/playwright.config.ts\napps/web/src/lib/outbound\n' >> .claude/skills/bootstrap/manifest.txt
  echo '{"name": "myapp"}' > package.json
  mkdir -p apps/web/src/lib/outbound apps/web/src/app
  printf '// Runs the end-to-end tests.\nexport default {};\n' > apps/web/playwright.config.ts
  echo 'export const send = () => {};' > apps/web/src/lib/outbound/index.ts
  # The project's own code, which the manifest does not list.
  echo '// Myapp forecasts a portfolio (architecture/decisions.md D7).' > apps/web/src/app/page.tsx
  git add . && git commit -q -m "an app"
}
copied="These files are copied into every new project"

scenario "passes copied app files that name no project, while a file the manifest does not list names it and cites a decision"
copied_app_files
# A word that only starts with the name is another word.
echo '// Myappnegro and myappcarlo.ts are not this project.' >> apps/web/playwright.config.ts
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "inventory ok"
expect_no_output "$copied"
expect_no_output "page.tsx"

scenario "fails a listed app file with the project's name in a comment, in any case, and names the file, the line and the word"
copied_app_files
echo '// The two screens Myapp supports.' >> apps/web/playwright.config.ts
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$copied"
expect_output "apps/web/playwright.config.ts:3:Myapp"
expect_no_output "outbound"
expect_no_output "page.tsx"
expect_no_output "inventory ok"

scenario "fails a file in a listed folder that cites an architecture decision or a product decision, and names each line"
copied_app_files
echo '// Retries once (architecture/decisions.md D626c).' >> apps/web/src/lib/outbound/index.ts
echo '// No queue (product/decisions/12.md).' >> apps/web/src/lib/outbound/index.ts
# Every project holds the factory's record.
echo '// A header is one line (.tinyfactory/decisions.md H176a).' >> apps/web/src/lib/outbound/index.ts
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$copied"
expect_output "apps/web/src/lib/outbound/index.ts:2:architecture/decisions.md"
expect_output "apps/web/src/lib/outbound/index.ts:3:product/decisions/"
expect_no_output "index.ts:4"
expect_no_output "playwright.config.ts"
expect_no_output "page.tsx"
expect_no_output "inventory ok"

scenario "stops with a message when the root package.json gives no name: that is not a project no file names"
copied_app_files
echo '{"private": true}' > package.json
echo '// The two screens Myapp supports.' >> apps/web/playwright.config.ts
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "could not read the project's name from the root package.json"
expect_output "were not checked"
expect_no_output "inventory ok"

scenario "stops with a message when the listed app files cannot be listed"
copied_app_files
git=$(command -v git)
stub git 'case "$*" in "ls-files -- apps/"*) exit 1 ;; esac; exec "'"$git"'" "$@"'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "could not list the files the manifest lists under apps/ with git ls-files, so nothing was checked"
expect_no_output "inventory ok"

scenario "stops with a message when the listed app files cannot be searched"
copied_app_files
grep=$(command -v grep)
stub grep 'case "$1" in -H) exit 2 ;; esac; exec "'"$grep"'" "$@"'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "could not search the files the manifest lists under apps/, so they were not checked"
expect_no_output "inventory ok"

scenario "passes an installed workflow that matches its source without reading main"
all_owned
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "inventory ok"
expect_no_output "could not be read"
expect_no_output "installed once this change merges"
expect_no_call "sleep"

scenario "lets through a source new to the branch, with no installed copy yet, as waiting to be installed"
merged_not_installed
git -C "$T/installer" push -q origin main
git pull -q origin main
git checkout -q -b change
echo new > .tinyfactory/workflows/deploy.yml
git add . && git commit -q -m "add a workflow"
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "installed once this change merges: .tinyfactory/workflows/deploy.yml"
expect_output "inventory ok"
expect_no_output "ci.yml"
expect_no_call "sleep"

scenario "stops with a message outside a git repository: that is not a repo with no stray file"
mkdir -p .claude/skills/bootstrap/templates .tinyfactory/scripts
echo .tinyfactory/scripts > .claude/skills/bootstrap/manifest.txt
: > .tinyfactory/plan.txt
: > STATUS.md
# The ceiling keeps git from finding a repository above the scenario, wherever TMPDIR points.
run env GIT_CEILING_DIRECTORIES="$T" "$scripts/check-inventory.sh"
expect_status 1
expect_output "check-inventory.sh must be run inside a git repository"
expect_output "nothing was checked"
expect_no_output "inventory ok"

scenario "passes a workflow change when main differs on the first read and matches on the second"
merged_not_installed
change_the_workflow
stub sleep "$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "installed once this change merges: .tinyfactory/workflows/ci.yml"
expect_output "inventory ok"
expect_no_output "already differs"
[ "$(grep -c '^sleep 10$' "$T/calls")" = 1 ] || fail "expected one wait of 10 seconds"

scenario "passes a checkout made between a merge and its install once main matches"
merged_not_installed
stub sleep "$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "installed on main since this checkout was made: .tinyfactory/workflows/ci.yml"
expect_output "inventory ok"
expect_no_output "was not installed"

scenario "passes when the install arrives on a later read"
merged_not_installed
change_the_workflow
stub sleep '[ "$(grep -c "^sleep" "$T/calls")" -lt 3 ] || '"$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "inventory ok"
[ "$(grep -c '^sleep 10$' "$T/calls")" = 3 ] || fail "expected three waits of 10 seconds"

scenario "passes in a pull request's checkout, which is shallow and holds no main, and fetches no history"
merged_not_installed
change_the_workflow
git push -q origin change
git clone -q --depth=1 --branch change "file://$T/origin" "$T/checkout"
cd "$T/checkout" || exit 1
stub sleep "$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "installed once this change merges: .tinyfactory/workflows/ci.yml"
expect_output "inventory ok"
[ "$(git rev-list --count FETCH_HEAD)" = 1 ] || fail "expected only main's last commit to be fetched"

scenario "fails a workflow change with the same message when main differs on every read, and says how long it waited"
merged_not_installed
change_the_workflow
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$already_differs"
expect_output "read main again every 10 seconds for 120 seconds"
expect_no_output "inventory ok"
[ "$(grep -c '^sleep 10$' "$T/calls")" = 12 ] || fail "expected twelve waits of 10 seconds, which is the 120 it says"

scenario "fails a change that was never installed after the same wait"
merged_not_installed
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$not_installed"
expect_output "read main again every 10 seconds for 120 seconds"
[ "$(grep -c '^sleep 10$' "$T/calls")" = 12 ] || fail "expected twelve waits of 10 seconds"

scenario "stops with a message when main cannot be read again"
merged_not_installed
change_the_workflow
stub sleep 'rm -rf "$T/origin"'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "main could not be read again to tell whether the install had arrived"
expect_output "ci.yml"
expect_no_output "already differs"
expect_no_output "inventory ok"
[ "$(grep -c '^sleep' "$T/calls")" = 1 ] || fail "expected it to stop at the first failed read"

scenario "does not wait for a workflow change whose source and installed copy match on main"
merged_not_installed
git -C "$T/installer" push -q origin main
git pull -q origin main
change_the_workflow
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "installed once this change merges: .tinyfactory/workflows/ci.yml"
expect_no_call "sleep"

scenario "does not wait before failing an installed copy that was edited directly"
merged_not_installed
git -C "$T/installer" push -q origin main
git pull -q origin main
echo edited > .github/workflows/ci.yml
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output ".github/workflows/ci.yml was edited directly."
expect_no_call "sleep"

scenario "stops with a message, without waiting, when main cannot be read the first time"
merged_not_installed
change_the_workflow
git push -q origin change
git clone -q --depth=1 --branch change "file://$T/origin" "$T/checkout"
cd "$T/checkout" || exit 1
rm -rf "$T/origin"
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "main could not be read to tell whether the change waits to be installed"
expect_no_output "inventory ok"
expect_no_call "sleep"

scenario "passes a checkout made before an install that main holds by the time main is read, and says it is one install behind"
merged_not_installed
change_something_else
checks_checkout
eval "$install_arrives"
stub sleep 'exit 0'
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "$behind"
expect_output "inventory ok"
expect_no_output "was edited directly"
expect_no_output "installed once this change merges"
expect_no_call "sleep"

scenario "one install behind, a change to the same workflow is still one to install once it merges"
merged_not_installed
change_the_workflow
checks_checkout
eval "$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "$behind"
expect_output "installed once this change merges: .tinyfactory/workflows/ci.yml"
expect_output "inventory ok"

scenario "one install behind: still fails an installed copy that differs from both its source and main"
merged_not_installed
change_something_else
echo edited > .github/workflows/ci.yml
git commit -q -am "edit the installed copy"
checks_checkout
eval "$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$edited"
expect_no_output "one install behind"
expect_no_output "inventory ok"

scenario "fails an installed copy put back to what it held before an install: the checkout was made with main as it is"
merged_not_installed
eval "$install_arrives"
git pull -q origin main
change_something_else
echo old > .github/workflows/ci.yml
git commit -q -am "undo the install"
checks_checkout
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$edited"
expect_no_output "one install behind"

scenario "fails an edit in a shallow checkout whose parent is not a commit of main"
merged_not_installed
eval "$install_arrives"
git pull -q origin main
change_something_else
echo old > .github/workflows/ci.yml
git commit -q -am "undo the install"
echo more > README.md
git commit -q -am "one more commit"
git push -q origin change
# Two commits deep, so that the parent can be read: it holds the edit, and is not main's.
git clone -q --depth=2 --branch change "file://$T/origin" "$T/checkout"
cd "$T/checkout" || exit 1
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$edited"
expect_no_output "one install behind"

scenario "fails as edited a checkout made with a main older than its last twenty commits"
merged_not_installed
change_something_else
checks_checkout
for n in $(seq 20); do git -C "$T/installer" commit -q --allow-empty -m "later commit $n"; done
eval "$install_arrives"
run "$scripts/check-inventory.sh"
expect_status 1
expect_output "$edited"
expect_no_output "one install behind"

scenario "stops with a message when main's last commits cannot be read to tell an install from an edit"
merged_not_installed
change_something_else
checks_checkout
eval "$install_arrives"
git=$(command -v git)
stub git 'case "$*" in *"--depth=20"*) exit 1 ;; esac; exec "'"$git"'" "$@"'
run "$scripts/check-inventory.sh"
expect_status 1
expect_output ".github/workflows/ci.yml differs from what main holds, and the last 20 commits of main could not be read to tell an install that landed after this checkout was made from an edit."
expect_no_output "was edited directly"
expect_no_output "one install behind"
expect_no_output "inventory ok"

scenario "fails a checkout one install behind in the workflow running the check: only a push starts a run with the workflow main holds"
merged_not_installed
change_something_else
checks_checkout
eval "$install_arrives"
stub sleep 'exit 0'
run env "$in_ci" "$scripts/check-inventory.sh"
expect_status 1
expect_output "$stale"
expect_no_output "this checkout is one install behind"
expect_no_output "was edited directly"
expect_no_output "inventory ok"
expect_no_call "sleep"

scenario "the same for a change to that workflow, and it is not said to wait to be installed"
merged_not_installed
change_the_workflow
checks_checkout
eval "$install_arrives"
run env "$in_ci" "$scripts/check-inventory.sh"
expect_status 1
expect_output "$stale"
expect_no_output "installed once this change merges"
expect_no_output "inventory ok"

scenario "passes a checkout one install behind in a workflow other than the one running the check"
merged_not_installed
change_something_else
checks_checkout
eval "$install_arrives"
run env "$in_another" "$scripts/check-inventory.sh"
expect_status 0
expect_output "$behind"
expect_output "inventory ok"

scenario "passes a checkout one install behind when main's commits are listed slower than they are read"
merged_not_installed
change_something_else
checks_checkout
eval "$install_arrives"
git=$(command -v git)
# A reader that stops at the commit it wanted closes the pipe on a list still being written.
stub git 'case "$1" in rev-list) "'"$git"'" "$@" | while IFS= read -r commit; do echo "$commit"; sleep 0.2; done; exit ;; esac; exec "'"$git"'" "$@"'
run "$scripts/check-inventory.sh"
expect_status 0
expect_output "$behind"
expect_output "inventory ok"

scenario "fails when the install that arrives during the wait is of the workflow running the check"
merged_not_installed
change_something_else
checks_checkout
stub sleep "$install_arrives"
run env "$in_ci" "$scripts/check-inventory.sh"
expect_status 1
expect_output "$stale"
expect_no_output "installed on main since this checkout was made"
expect_no_output "still differ"
expect_no_output "inventory ok"
[ "$(grep -c '^sleep 10$' "$T/calls")" = 1 ] || fail "expected one wait of 10 seconds"

scenario "passes when the install that arrives during the wait is of another workflow"
merged_not_installed
change_something_else
checks_checkout
stub sleep "$install_arrives"
run env "$in_another" "$scripts/check-inventory.sh"
expect_status 0
expect_output "installed on main since this checkout was made: .tinyfactory/workflows/ci.yml"
expect_output "inventory ok"

scenario "in the workflow running the check, an edited copy is still called edited"
merged_not_installed
change_something_else
echo edited > .github/workflows/ci.yml
git commit -q -am "edit the installed copy"
checks_checkout
eval "$install_arrives"
run env "$in_ci" "$scripts/check-inventory.sh"
expect_status 1
expect_output "$edited"
expect_no_output "an install behind"

scenario "passes in the workflow running the check when main's source is put back during the wait: this run's copy is main's"
merged_not_installed
change_something_else
checks_checkout
git -C "$T/installer" reset -q --hard HEAD~1
echo old > "$T/installer/.tinyfactory/workflows/ci.yml"
git -C "$T/installer" commit -q -am "put the source back"
stub sleep "$install_arrives"
run env "$in_ci" "$scripts/check-inventory.sh"
expect_status 0
expect_output "inventory ok"
expect_no_output "an install behind"
