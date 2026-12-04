#!/usr/bin/env bash
# Stubs for outside commands and checks on what a script then did, sourced by every test here.
# Usage: . "$(dirname "$0")/helpers.sh"
#        scenario "merges exactly the commit that was checked"   # a fresh, empty directory
#        stub gh 'case "$*" in "pr merge"*) exit 0 ;; *) exit 1 ;; esac'
#        run "$scripts/merge-group.sh" 7 abc123                         # sets $out and $status
#        expect_status 0
#        expect_call "gh pr merge 7 --squash --delete-branch --match-head-commit abc123"
#        real pnpm node                                          # only for a scenario that needs the machine's own
#        A file prints `ok - <n> scenarios passed` when every scenario passes, which test-factory.sh counts, and
#        otherwise `not ok - <name>` for each failed scenario, with what it expected and what the script printed and called.
set -u

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
# shellcheck disable=SC2034
scripts="$root/.tinyfactory/scripts"

# Its real path, which is what git prints for a repo inside it: a Mac's temporary folder is reached through a link.
_base=$(cd "$(mktemp -d)" && pwd -P)
_path="$PATH"
# A stub starts this bash, the first on the machine's PATH, by its path: through env, every call started one more process.
_bash=$(type -P bash)
_home="$HOME"
_count=0
_failed=0
_name=""
_problems=""
out=""
status=""
replaced=""

# What a workflow would set is taken away, so a test passes or fails the same in CI as on a laptop.
unset BOARD_TOKEN PRODUCTION_URL GITHUB_BASE_REF GH_TOKEN GITHUB_TOKEN GITHUB_WORKFLOW_REF GITHUB_WORKFLOW_SHA
unset MODEL AGENT_MODEL AGENT_MODEL_FALLBACK IN_PROGRESS_LIMIT
# The tests that need a git repo make their own; it must not depend on who runs them.
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

_close() {
  [ -n "$_name" ] || return 0
  if [ -n "$_problems" ]; then
    _failed=1
    echo "not ok - $_name"
    printf '%s' "$_problems" | sed 's/^/    /'
    echo "    the script exited ${status:-without being run} and printed:"
    sed 's/^/      /' <<<"$out"
    echo "    the outside calls it made:"
    sed 's/^/      /' "$T/calls"
  fi
  _name=""
}

# A test file that broke half-way (an unset variable, a typo) keeps its exit code, so it does not read as passed.
# A passed scenario prints nothing: an agent reads every line a test file prints again on each later turn.
trap '_code=$?; _close; cd /; rm -rf "$_base"; [ "$_code" -eq 0 ] || exit "$_code"
  [ "$_failed" -ne 0 ] || [ "$_count" -eq 0 ] || echo "ok - $_count scenarios passed"; exit "$_failed"' EXIT

# The only real commands a scenario reaches unasked: none opens a window, signs in or calls a
# service when a script gives it no address.
_tools=" awk basename bash cat chmod cmp comm cp cut date diff dirname echo env expr false find getconf git grep gzip head jq ln locale ls mkdir mktemp mv od paste perl printf python3 readlink rm rmdir sed seq sh sha256sum shasum shellcheck sleep sort tail tar tee touch tr true uname uniq wc xargs yes "
mkdir "$_base/tools" "$_base/blocked"
# Any other command the machine has says that it was blocked, where bash would say only that it was not found.
printf '#!/bin/sh\necho "no stub was given for: ${0##*/} $*" >&2\nexit 97\n' > "$_base/block"
chmod +x "$_base/block"
# One process makes every link. The first of a name on the machine's PATH is the one a script would have run.
python3 -c '
import os, sys
base, tools = sys.argv[1], sys.argv[2].split()
for folder in os.environ["PATH"].split(":"):
    try:
        names = os.listdir(folder or ".")
    except OSError:
        continue
    for name in names:
        file = os.path.join(folder or ".", name)
        if os.path.isfile(file) and os.access(file, os.X_OK):
            link = os.path.join(base, "tools" if name in tools else "blocked", name)
            if not os.path.lexists(link):
                os.symlink(file if name in tools else os.path.join(base, "block"), link)
' "$_base" "$_tools" || { echo "helpers.sh could not list the machine's commands with python3, so no test was run."; exit 1; }

# The stubs of gh, curl and npx reject every call and record it, so that a test shows a call it gave no answer for.
scenario() {
  _close
  _name="$1"; _problems=""; out=""; status=""
  _count=$((_count + 1))
  T="$_base/$_count"
  mkdir -p "$T/bin" "$T/work" "$T/tmp" "$T/home"
  : > "$T/calls"
  # An empty HOME, so that no command reads a real login or key.
  export T TMPDIR="$T/tmp" HOME="$T/home" PATH="$T/bin:$_base/tools:$_base/blocked"
  cd "$T/work" || exit 1
  local command
  for command in gh curl npx; do
    stub "$command" "echo \"no stub was given for: $command \$*\" >&2; exit 97"
  done
}

# What every stub defines: `json '<data>' "$@"` answers as gh does, and `json_jq '<program>' [jq option]... -- "$@"`
# answers so with what the program makes, in one jq.
read -r -d '' _stub_functions <<'EOF' || true
json() {
  local data="$1" filter=""
  shift
  while [ $# -gt 0 ]; do
    if [ "$1" = --jq ] || [ "$1" = -q ]; then filter="$2"; fi
    shift
  done
  if [ -n "$filter" ]; then jq -r "$filter" <<<"$data"; else printf '%s\n' "$data"; fi
}
json_jq() {
  local program="$1" options=() filter="."
  shift
  while [ "$1" != -- ]; do options+=("$1"); shift; done
  shift
  while [ $# -gt 0 ]; do
    if [ "$1" = --jq ] || [ "$1" = -q ]; then filter="$2"; fi
    shift
  done
  jq -rn "${options[@]}" "($program) | $filter"
}
# ci_runs '<runs>' "$@": answers as GitHub lists a workflow's runs. Each run is written with ci-run.sh's field names,
# and with "repository" naming the fork it came from, if it came from one.
ci_runs() {
  local data="$1"
  shift
  json "$(jq -c '{workflow_runs: map({id: .databaseId, status, conclusion: (if (.conclusion // "") == "" then null else .conclusion end),
    run_attempt: .attempt, repository: {full_name: "owner/repo"}, head_repository: {full_name: (.repository // "owner/repo")}})}' <<<"$data")" "$@"
}
EOF
# Each stub bash has parsed, between two of $_separator: a test file writes most of its stubs again in each scenario.
_separator=$'\n#parsed#\n'
_parsed=""

# stub <command> <bash>: records the call in $T/calls, then runs the bash, which can use the functions above.
stub() {
  local text error
  text=$(printf '#!%s\nprintf "%%s\\n" "%s $*" >> "$T/calls"\n%s\n%s' "$_bash" "$1" "$_stub_functions" "$2")
  printf '%s\n' "$text" > "$T/bin/$1"
  chmod +x "$T/bin/$1"
  case "$_parsed" in *"$_separator$text$_separator"*) return 0 ;; esac
  # A stub that does not parse fails every call, so a failure scenario would pass whatever the script does.
  if error=$(bash -n "$T/bin/$1" 2>&1); then
    _parsed+="$_separator$text$_separator"
  else
    fail "the stub for $1 does not parse: $error"
  fi
}

# sessions_on_github "$@": answers a gh stub's git/trees and git/blobs calls from the folders of $T/sessions.
sessions_on_github() {
  local at="${2#*/git/}" entry entries=""
  case "$at" in
    blobs/*) at=${at#blobs/}; cat "$T/sessions/${at/@//}" ;;
    trees/*)
      at=${at#trees/}
      [ "$at" != sessions ] || at=""
      for entry in "$T/sessions/$at"/*; do
        [ -e "$entry" ] || continue
        entries+=$(jq -nc --arg in "$at" --arg path "${entry##*/}" --arg type "$([ -d "$entry" ] && echo tree || echo blob)" \
          '{path: $path, type: $type, sha: (if $in == "" then $path else $in + "@" + $path end)}')$'\n'
      done
      json "$(jq -sc --argjson cut "$([ -e "$T/truncated" ] && echo true || echo false)" '{tree: ., truncated: $cut}' <<<"$entries")" "$@" ;;
  esac
}
export -f sessions_on_github

# limit_on_github: answers a gh stub's read of the hold usage-limit.sh keeps: from the sessions branch of the repo
# sessions_remote made, which the script's own pushes reach, or else from $T/usage-limit. With no such file it
# answers as GitHub does for one the branch does not hold.
limit_on_github() {
  if [ -d "$T/remote.git" ]; then
    git --git-dir="$T/remote.git" show sessions:usage-limit 2>/dev/null && return 0
  elif [ -e "$T/usage-limit" ]; then
    cat "$T/usage-limit"
    return 0
  fi
  echo "gh: Not Found (HTTP 404)" >&2
  return 1
}
export -f limit_on_github

# waiting_on_github "$@": answers a gh stub's calls from start-waiting.sh, which a script that frees a slot runs.
# $T/ready holds the open issues labelled ready, $T/issues and $T/pulls what in-progress.sh reads: each `[]` when absent.
# $T/usage-limit holds the hold of the Claude usage limit, and none holds when absent.
# $T/open holds every open issue and pull request. A ticket with a lower number has carried ready longer.
waiting_on_github() {
  local file n
  case "$*" in
    "api repos/{owner}/{repo}/contents/usage-limit?ref=sessions "*) limit_on_github; return ;;
    "api repos/{owner}/{repo}/issues?state=open&labels=ready&per_page=100 --paginate --jq "*) file=ready ;;
    "api repos/{owner}/{repo}/issues?state=open&per_page=100 --paginate --jq "*) file=open ;;
    "api repos/{owner}/{repo}/issues/"*"/comments?per_page=100 --paginate --jq "*) json '[]' "$@"; return ;;
    "api repos/{owner}/{repo}/issues?state=open&labels=in-progress&per_page=100 --paginate --jq "*) file=issues ;;
    "pr list --state open --limit 100 --json number,headRefName,author,labels,isDraft") file=pulls ;;
    "api repos/{owner}/{repo}/issues/"*"/events?per_page=100 --paginate --jq "*)
      n=${2#*/issues/}; n=${n%/events*}
      json "[{\"id\":$n,\"event\":\"labeled\",\"label\":{\"name\":\"ready\"}}]" "$@"
      return ;;
    # A ticket the list of ready does not hold yet, whose body names no other.
    "api repos/{owner}/{repo}/issues/"*" --jq "*) json "{\"number\":${2##*/}}" "$@"; return ;;
    "workflow run implement.yml -f issue="*) return 0 ;;
    *) echo "unexpected call: gh $*" >&2; return 1 ;;
  esac
  [ -e "$T/$file" ] || echo '[]' > "$T/$file"
  json "$(cat "$T/$file")" "$@"
}
export -f waiting_on_github

# real <command>...: lets this scenario run the machine's own command, which is outside the list above.
real() {
  local command found
  for command in "$@"; do
    if found=$(PATH="$_path" type -P "$command"); then
      # Not a link: pnpm's own script finds its files by the folder it was called from.
      printf '#!/bin/sh\nexec "%s" "$@"\n' "$found" > "$T/bin/$command"
      chmod +x "$T/bin/$command"
    else
      fail "real found no $command on this machine"
    fi
  done
}

# expression <context>: the value of the GitHub Actions expression on standard input, written without its ${{ }}, worked
# out with the JSON <context>, such as {"vars": {"AGENT_EFFORT": "high"}}. Python's `or` and `and` give back an operand,
# as `||` and `&&` do.
expression() {
  python3 -c '
import json, re, sys
context, values = json.loads(sys.argv[1]), {}
def name(match):
    if match.group(0).startswith("\x27"):
        return match.group(0)
    value = context
    for key in match.group(0).split("."):
        value = value.get(key) if isinstance(value, dict) else None
    values[f"v{len(values)}"] = value
    return f"v{len(values) - 1}"
expression = re.sub(r"\x27[^\x27]*\x27|[A-Za-z_][\w.-]*", name, sys.stdin.read())
print(eval(expression.replace("||", " or ").replace("&&", " and "), {}, values) or "")' "$1"
}

run() {
  status=0
  out=$("$@" 2>&1) || status=$?
}

# in_terminal <command>...: runs the command with a terminal as its output, and passes on what it wrote and its exit code.
in_terminal() {
  python3 -c '
import os, pty, sys
sys.exit(os.waitstatus_to_exitcode(pty.spawn(sys.argv[1:])))' "$@" </dev/null
}

# at_terminal <answer> <command>...: runs the command with a terminal as its input, at which a person types the answer.
at_terminal() {
  python3 -c '
import os, pty, subprocess, sys
terminal, keyboard = pty.openpty()
os.write(terminal, (sys.argv[1] + "\n").encode())
sys.exit(subprocess.run(sys.argv[2:], stdin=keyboard).returncode)' "$@"
}

fail() { _problems+="$1"$'\n'; }

# replace_first <text> <old> <new>: sets $replaced to the text with its first <old> replaced, as written.
replace_first() {
  local before after
  replaced="$1"
  case "$1" in
    *"$2"*) ;;
    *) fail "replace_first found nothing to replace: $2"; return 0 ;;
  esac
  before=${1%%"$2"*}
  after=${1#*"$2"}
  replaced="$before$3$after"
}

expect_status() {
  [ "$status" = "$1" ] || fail "expected exit $1, got $status"
}
expect_failure() {
  [ "$status" != 0 ] || fail "expected a failing exit, got 0"
}
expect_output() {
  [[ "$out" == *"$1"* ]] || fail "expected the output to hold: $1"
}
expect_no_output() {
  [[ "$out" != *"$1"* ]] || fail "expected the output not to hold: $1"
}
expect_call() {
  [[ "$(<"$T/calls")" == *"$1"* ]] || fail "expected the call: $1"
}
# expect_first_line <call> <line>: the comment the call posts starts with the line, on a line of its own.
expect_first_line() {
  [[ "$(<"$T/calls")" == *"$1 $2"$'\n\n'* ]] || fail "expected the comment of \`$1\` to start with the line: $2"
}
expect_no_call() {
  [[ "$(<"$T/calls")" != *"$1"* ]] || fail "expected no call like: $1"
}
calls() { grep -cF -- "$1" "$T/calls" || true; }
expect_calls() {
  [ "$(calls "$2")" = "$1" ] || fail "expected $1 of the call, got $(calls "$2"): $2"
}
