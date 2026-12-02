#!/usr/bin/env bash
# Tests for .claude/skills/bootstrap/scripts/bootstrap.sh: which steps a setup runs, and where it stops.
. "$(dirname "$0")/helpers.sh"

# setup: a copy of bootstrap.sh beside stubs for its steps. Each writes its name to $T/steps and the pager gh
# would use to $T/pagers; the one named in $T/fails exits 1, and the one in $T/fails-again exits 1 when run a second
# time. The one named in $T/asks leaves a click to the owner, and the one in $T/asks-once leaves it on its first run
# only. Deploy gives the closing summary production's address. GitHub holds the open issues in $T/issues.json.
setup() {
  mkdir -p "$T/setup"
  cp "$root/.claude/skills/bootstrap/scripts/bootstrap.sh" "$root/.claude/skills/bootstrap/scripts/present.sh" "$T/setup/"
  : > "$T/steps"
  : > "$T/fails"
  : > "$T/asks"
  : > "$T/asks-once"
  : > "$T/fails-again"
  echo '[]' > "$T/issues.json"
  stub gh '
    case "$1 $2" in
      "api user") json "{\"login\":\"owner\"}" "$@" ;;
      "issue list") json "$(cat "$T/issues.json")" "$@" ;;
      "issue create"|"issue edit"|"issue close") ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
  local step
  for step in preflight scaffold purpose github vercel database database-key sign-in preview-access board board-token workflow-app console-app agent-token deploy; do
    cat > "$T/setup/$step.sh" <<EOF
#!/usr/bin/env bash
. "\$(dirname "\$0")/present.sh"
echo "$step" >> "\$T/steps"
echo "\${GH_PAGER-unset}" >> "\$T/pagers"
runs=\$(grep -cx "$step" "\$T/steps")
if grep -qx "$step" "\$T/asks" || { grep -qx "$step" "\$T/asks-once" && [ "\$runs" = 1 ]; }; then
  mark needs-owner "$step: a click is left for you"
else
  mark done "$step ok"
fi
[ "$step" != deploy ] || [ -s "\$SETUP_NEEDS_OWNER" ] || echo https://shop.example > "\$SETUP_PRODUCTION"
! grep -qx "$step" "\$T/fails" && ! { grep -qx "$step" "\$T/fails-again" && [ "\$runs" -gt 1 ]; }
EOF
    chmod +x "$T/setup/$step.sh"
  done
}
# committed <path>...: this folder is a git repository whose one commit holds these files.
committed() {
  git init --quiet .
  local path
  for path in "$@"; do mkdir -p "$(dirname "$path")"; echo x > "$path"; done
  git add --all
  git commit --quiet -m "first commit"
}
ran() { grep -qx "$1" "$T/steps" || fail "expected the step $1 to run"; }
did_not_run() { ! grep -qx "$1" "$T/steps" || fail "expected the step $1 not to run"; }

scenario "runs the scaffold in a folder that is no git repository"
setup
run "$T/setup/bootstrap.sh" shop
expect_status 0
ran scaffold
ran deploy
expect_output "bootstrap complete: shop"

scenario "skips the scaffold where the first commit holds the app and the factory's scripts"
setup
committed apps/web/package.json .tinyfactory/scripts/merge-group.sh
run "$T/setup/bootstrap.sh" shop
expect_status 0
did_not_run scaffold
ran purpose
expect_output "scaffold ok: shop has its first commit already"

scenario "runs the scaffold in a repository whose commit holds no scaffold, such as a clone with only a README"
setup
committed README.md
run "$T/setup/bootstrap.sh" shop
expect_status 0
ran scaffold

scenario "stops at the step that fails, says which, and runs none after it"
setup
echo vercel > "$T/fails"
run "$T/setup/bootstrap.sh" shop
expect_status 1
expect_output "Setup stopped at vercel."
ran github
did_not_run database

scenario "in a terminal, heads each step in bold with its number out of fifteen, and marks each end in its colour"
setup
echo vercel > "$T/fails"
echo purpose > "$T/asks"
run in_terminal "$T/setup/bootstrap.sh" shop
expect_status 1
expect_output $'\033[1m[1/15] preflight\033[0m'
expect_output $'\033[1m[5/15] vercel\033[0m'
expect_output $'\033[32m✓\033[0m preflight ok'
expect_output $'\033[33m!\033[0m purpose: a click is left for you'
expect_output $'\033[31m✗\033[0m Setup stopped at vercel.'

scenario "ends a run that left nothing to the owner by saying where production answers and what to do next"
setup
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_output "$(printf '\n\n[15/15] deploy\n')"
expect_output "✓ shop is live: https://shop.example runs the commit on main"
expect_output "File a ticket, then add the \`ready\` label to it"
expect_no_output "run the same command again"
expect_no_call "gh issue create"

scenario "ends a run by listing each step that left something to the owner, in one block"
setup
printf 'database\nboard\n' > "$T/asks"
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_output "$(printf 'run the same command again: it confirms each.\n  database: a click is left for you\n  board: a click is left for you\n')"
expect_no_output "bootstrap complete"
expect_no_output "is live"
[ -z "$(ls -A "$TMPDIR")" ] || fail "left behind in the temporary directory: $(ls -A "$TMPDIR")"

scenario "leaves out of the closing list what the owner did before setup ended"
setup
printf 'database\nboard\n' > "$T/asks"
echo vercel > "$T/asks-once"
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_output "$(printf 'run the same command again: it confirms each.\n  database: a click is left for you\n  board: a click is left for you\n')"
expect_no_output "  vercel: a click is left for you"

scenario "ends as a run that left nothing to the owner when the owner did everything before setup ended"
setup
printf 'vercel\nboard\n' > "$T/asks-once"
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_output "✓ shop is live: https://shop.example runs the commit on main"
expect_output "bootstrap complete: shop"
expect_no_output "run the same command again"

scenario "stops, saying which step, when a step that left something fails when asked again"
setup
echo board > "$T/asks"
echo board > "$T/fails-again"
run "$T/setup/bootstrap.sh" shop
expect_status 1
expect_output "Setup stopped at board, checking again what it left for you."
did_not_run deploy

setup_issue='[{"number":7,"title":"Finish setting up the factory"}]'

scenario "files what is left for the owner as one needs-human issue, with each step's clicks"
setup
echo board > "$T/asks"
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_calls 1 "gh issue create -R owner/shop --title Finish setting up the factory --label needs-human --body Do what each step left for you"
expect_call "$(printf '```text\nboard: a click is left for you\n```')"

scenario "updates the open issue with what is left, and files no second"
setup
echo board > "$T/asks"
echo "$setup_issue" > "$T/issues.json"
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_calls 1 "gh issue edit 7 -R owner/shop --body Do what each step left for you"
expect_no_call "issue create"

scenario "closes the open issue when nothing is left for the owner, and files none"
setup
echo "$setup_issue" > "$T/issues.json"
run "$T/setup/bootstrap.sh" shop
expect_status 0
expect_calls 1 "gh issue close 7 -R owner/shop --reason completed"
expect_no_call "issue create"
expect_output "bootstrap complete: shop"

# words <text>: the text without escape codes and the box, its spaces and line ends as one space each.
words() { sed -E $'s/\033\\[[0-9;]*m//g' <<<"$1" | tr -d '\r' | sed 's/[┌─│└]//g' | tr -s ' \n' ' '; }

scenario "prints no escape code and no box, and the same words, into a pipe and with NO_COLOR set"
setup
echo board > "$T/asks"
run in_terminal "$T/setup/bootstrap.sh" shop
styled=$out
expect_output "┌──"
run "$T/setup/bootstrap.sh" shop
expect_no_output $'\033'
expect_no_output "┌"
expect_no_output "│"
[ "$(words "$out")" = "$(words "$styled")" ] || fail "expected the same words as in a terminal, which printed: $styled"
piped=$out
run in_terminal env NO_COLOR=1 "$T/setup/bootstrap.sh" shop
expect_no_output $'\033'
expect_no_output "┌"
[ "$(tr -d '\r' <<<"$out")" = "$piped" ] || fail "expected NO_COLOR to print what a pipe gets, which was: $piped"

scenario "starts each of the fifteen steps with gh told never to page, also where the owner's shell names a pager"
setup
run env GH_PAGER=less "$T/setup/bootstrap.sh" shop
expect_status 0
[ "$(sort "$T/pagers" | uniq -c | tr -s ' ')" = " 15 cat" ] || fail "expected GH_PAGER=cat in all fifteen steps, got: $(tr '\n' ' ' < "$T/pagers")"

# purpose.sh, scaffold.sh and database.sh call no gh, so they have nothing to page.
for step in preflight github vercel database-key sign-in preview-access board board-token workflow-app console-app agent-token deploy; do
  scenario "$step.sh, run by itself, calls gh told never to page"
  stub gh 'echo "${GH_PAGER-unset}" >> "$T/pagers"; exit 1'
  # sign-in.sh reads PURPOSE.md, the app's packages and the Vercel project's variables before it calls gh.
  echo "A shop." > PURPOSE.md
  mkdir -p apps/web
  echo '{"dependencies":{"@neondatabase/auth":"0.7.0-beta"}}' > apps/web/package.json
  stub npx 'echo "{\"envs\": []}"'
  run env GH_PAGER=less "$root/.claude/skills/bootstrap/scripts/$step.sh" shop
  touch "$T/pagers"
  [ "$(sort -u "$T/pagers")" = cat ] || fail "expected GH_PAGER=cat at each call of gh, got: $(tr '\n' ' ' < "$T/pagers")"
done
