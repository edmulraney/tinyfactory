#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/check-action-pins.sh, with zizmor's report and exit code stood in.
. "$(dirname "$0")/helpers.sh"

# finding <ident> <file> <row from 0> <text>: one finding as zizmor's JSON report gives it.
finding() {
  printf '{"ident":"%s","desc":"what %s found","locations":[{"symbolic":{"key":{"Local":{"verbatim_path":"%s"}},"kind":"Related"},"concrete":{"location":{"start_point":{"row":0}},"feature":"other"}},{"symbolic":{"key":{"Local":{"verbatim_path":"%s"}},"kind":"Primary"},"concrete":{"location":{"start_point":{"row":%s}},"feature":"%s\\n"}}]}' \
    "$1" "$1" "$2" "$2" "$3" "$4"
}

# A repo with two workflows and an action; zizmor answers $T/report with the exit code in $T/code, and records its token.
repo() {
  git init -q -b main .
  mkdir -p .tinyfactory/workflows .github/actions/setup
  echo 'name: ci' > .tinyfactory/workflows/ci.yml
  echo 'name: fix' > .tinyfactory/workflows/fix.yml
  echo 'name: setup' > .github/actions/setup/action.yml
  git add .
  echo '[]' > "$T/report"
  echo 0 > "$T/code"
  stub zizmor 'echo "zizmor token: $GH_TOKEN" >> "$T/calls"; echo "zizmor said this" >&2; cat "$T/report"; exit "$(cat "$T/code")"'
}

scenario "passes when zizmor finds no foreign or mislabelled pin, whatever else it finds, and audits every workflow and action"
repo
export GH_TOKEN=from-the-job
printf '[%s]' "$(finding unpinned-uses .tinyfactory/workflows/ci.yml 3 'uses: actions/checkout@v4')" > "$T/report"
echo 13 > "$T/code"
run "$scripts/check-action-pins.sh"
expect_status 0
expect_output "action pins ok: 3 files checked"
expect_call "zizmor --format=json --no-config --no-ignores .github/actions/setup/action.yml .tinyfactory/workflows/ci.yml .tinyfactory/workflows/fix.yml"
expect_call "zizmor token: from-the-job"
expect_no_call "gh "
[ -z "$(ls -A "$TMPDIR")" ] || fail "expected no temporary file left behind, found: $(ls -A "$TMPDIR")"
unset GH_TOKEN

scenario "fails on a commit that is not in the action's repository, naming the file, the line and the pin"
repo
export GITHUB_TOKEN=from-the-runner
printf '[%s]' "$(finding impostor-commit .tinyfactory/workflows/fix.yml 8 'uses: some/action@0000000000000000000000000000000000000001 # v1')" > "$T/report"
echo 14 > "$T/code"
run "$scripts/check-action-pins.sh"
expect_status 1
expect_output "is not in the action's repository"
expect_output "  .tinyfactory/workflows/fix.yml:9: impostor-commit: what impostor-commit found: uses: some/action@0000000000000000000000000000000000000001 # v1"
expect_call "zizmor token: from-the-runner"
expect_no_output "action pins ok"
unset GITHUB_TOKEN

scenario "fails on a commit that is not the one behind the tag its comment names"
repo
export GH_TOKEN=from-the-job
printf '[%s,%s]' "$(finding template-injection .tinyfactory/workflows/ci.yml 1 'run: x')" "$(finding ref-version-mismatch .github/actions/setup/action.yml 9 'v4.2.0')" > "$T/report"
echo 12 > "$T/code"
run "$scripts/check-action-pins.sh"
expect_status 1
expect_output "  .github/actions/setup/action.yml:10: ref-version-mismatch: what ref-version-mismatch found: v4.2.0"
expect_no_output "template-injection"
unset GH_TOKEN

scenario "stops with zizmor's message when it fails, such as when GitHub cannot be reached"
repo
export GH_TOKEN=from-the-job
echo 1 > "$T/code"
echo '' > "$T/report"
run "$scripts/check-action-pins.sh"
expect_status 1
expect_output "zizmor said this"
expect_output "zizmor failed (exit 1) before it could check every pinned action against GitHub, so no pin was checked"
expect_no_output "action pins ok"
[ -z "$(ls -A "$TMPDIR")" ] || fail "expected no temporary file left behind, found: $(ls -A "$TMPDIR")"
unset GH_TOKEN

scenario "stops when zizmor's report cannot be read, rather than reading it as no finding"
repo
export GH_TOKEN=from-the-job
echo 'not json' > "$T/report"
run "$scripts/check-action-pins.sh"
expect_status 1
expect_output "could not read zizmor's report, so no pin was checked"
expect_no_output "action pins ok"
unset GH_TOKEN

# claude_code <version in ci.yml> <version in fix.yml>: ci.yml pins claude-code-action, fix.yml installs Claude Code
# itself, and GitHub answers the source of the pinned commit from $T/run.ts, which installs 2.1.330.
claude_code() {
  repo
  pin=0123456789abcdef0123456789abcdef01234567
  printf 'name: ci\njobs:\n  build:\n    steps:\n      - uses: anthropics/claude-code-action@%s # v1.0.286\n      # install.sh | bash -s -- 0.0.1\n      - run: curl -fsSL https://claude.ai/install.sh | bash -s -- %s\n' "$pin" "$1" > .tinyfactory/workflows/ci.yml
  printf 'name: fix\njobs:\n  fix:\n    steps:\n      - run: npm install -g @anthropic-ai/claude-code@%s\n' "$2" > .tinyfactory/workflows/fix.yml
  printf '  const claudeCodeVersion = "2.1.330";\n' > "$T/run.ts"
  stub gh 'case "$*" in
    "api -H Accept: application/vnd.github.raw repos/anthropics/claude-code-action/contents/src/entrypoints/run.ts?ref='"$pin"'") cat "$T/run.ts" ;;
    *) echo "unexpected call: gh $*" >&2; exit 1 ;;
  esac'
  export GH_TOKEN=from-the-job
}

scenario "passes when each workflow's own install of Claude Code is the version the pinned claude-code-action installs"
claude_code 2.1.330 2.1.330
run "$scripts/check-action-pins.sh"
expect_status 0
expect_output "action pins ok: 3 files checked"
expect_call "gh api -H Accept: application/vnd.github.raw repos/anthropics/claude-code-action/contents/src/entrypoints/run.ts?ref=$pin"
unset GH_TOKEN

scenario "fails when a workflow installs another Claude Code than the pinned claude-code-action, as a new pin left behind would"
claude_code 2.1.330 2.1.200
run "$scripts/check-action-pins.sh"
expect_failure
expect_output "claude-code-action@$pin installs Claude Code 2.1.330, and a workflow installs 2.1.200 itself. Install 2.1.330, so that every session runs the same release."
expect_no_output "action pins ok"
unset GH_TOKEN

scenario "stops with a message when GitHub does not give the pinned claude-code-action's source"
claude_code 2.1.330 2.1.330
stub gh 'echo "gh: HTTP 502" >&2; exit 1'
run "$scripts/check-action-pins.sh"
expect_failure
expect_output "Could not read from GitHub which Claude Code claude-code-action@$pin installs, so the workflows' own installs of Claude Code were not checked against it."
unset GH_TOKEN

scenario "stops with a message when the pinned claude-code-action's source names no version"
claude_code 2.1.330 2.1.330
printf 'export const version = process.env.VERSION;\n' > "$T/run.ts"
run "$scripts/check-action-pins.sh"
expect_failure
expect_output "src/entrypoints/run.ts of claude-code-action@$pin names no claudeCodeVersion"
unset GH_TOKEN

scenario "takes the token of the gh login when no token is set"
repo
stub gh 'case "$*" in "auth token") echo from-the-login ;; *) exit 1 ;; esac'
run "$scripts/check-action-pins.sh"
expect_status 0
expect_call "zizmor token: from-the-login"

scenario "fails without a token rather than let zizmor skip the audits that ask GitHub"
repo
stub gh 'echo "You are not logged into any GitHub hosts." >&2; exit 1'
run "$scripts/check-action-pins.sh"
expect_status 1
expect_output "needs a GitHub token"
expect_output "No pin was checked."
expect_no_call "zizmor "

scenario "passes, saying so, where zizmor is not installed"
repo
rm "$T/bin/zizmor"
for command in bash env git jq mktemp wc tr cat rm; do
  ln -s "$(command -v "$command")" "$T/bin/$command"
done
export GH_TOKEN=from-the-job
PATH="$T/bin" run "$scripts/check-action-pins.sh"
expect_status 0
expect_output "zizmor is not installed; no pinned action was checked against its repository"
unset GH_TOKEN

scenario "passes, calling nothing, in a repo with no workflow or action"
git init -q -b main .
stub zizmor 'exit 1'
run "$scripts/check-action-pins.sh"
expect_status 0
expect_output "no workflow or action to check"
expect_no_call "zizmor "

scenario "stops with a message when the workflows cannot be listed: that is not a repo with none"
repo
real_git=$(command -v git)
stub git "case \"\$*\" in ls-files*) exit 1 ;; *) exec $real_git \"\$@\" ;; esac"
export GH_TOKEN=from-the-job
run "$scripts/check-action-pins.sh"
expect_status 1
expect_output "could not list the workflows and actions with git ls-files, so no pin was checked"
expect_no_call "zizmor "
unset GH_TOKEN

scenario "lint.sh runs the check"
grep -qxF '.tinyfactory/scripts/check-action-pins.sh' "$scripts/lint.sh" || fail "expected lint.sh, which both run, to run check-action-pins.sh"
