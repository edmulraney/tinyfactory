#!/usr/bin/env bash
# Lints the factory's scripts and workflows: headers, commands for a person, triggers, tools, Claude Code pins, lists.
# Usage: check-factory.sh   (from the repo root)
set -euo pipefail

# A listing that failed is not a repo with no script in it. A new file is listed before it is added: unlisted, it passed lint locally (#464).
if ! scripts=$(git ls-files --cached --others --exclude-standard '.tinyfactory/scripts/*.sh' '.tinyfactory/runner/*.sh' '.tinyfactory/tests/*.sh' '.claude/skills/bootstrap/scripts/*.sh'); then
  echo "check-factory.sh must be run inside a git repository: it could not list the scripts with git ls-files, so nothing was checked."
  exit 1
fi
failed=0
for script in $scripts; do
  bash -n "$script" || failed=1
done
if command -v shellcheck >/dev/null; then
  # Errors only: style findings are not worth a red build.
  # shellcheck disable=SC2086
  shellcheck --severity=error $scripts || failed=1
else
  echo "shellcheck is not installed; only syntax was checked"
fi
# A Mac's bash 3.2 reads this ${name/old/new} differently.
for script in $scripts; do
  if found=$(grep -nE '\$\{[A-Za-z_0-9]+//?[^}]*(["'"'"']|$)' "$script"); then
    echo "$script: a \${name/old/new} substitution holds a quote or spans lines, which the bash 3.2 of a Mac reads differently from bash 5. Put the old and new text in variables, or use replace_first from .tinyfactory/tests/helpers.sh:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# A Mac's bash 3.2 expands this brace list and bash 5 does not: 27 tests once failed on a Mac (#121). D is an open double quote, P an open $( .
# A line ending in a backslash is read with the next: a list on the second line of a substitution got past (#862).
for script in $scripts; do
  found=$(awk '{
    if (joined == "") start = FNR
    joined = joined $0
    if (match($0, /\\+$/) && RLENGTH % 2 == 1) { joined = substr(joined, 1, length(joined) - 1); next }
    whole = joined
    joined = ""
    line = whole
    gsub(/\\./, "", line)
    open = ""
    for (i = 1; i <= length(line); i++) {
      c = substr(line, i, 1)
      next_c = substr(line, i + 1, 1)
      top = substr(open, length(open))
      if (c == "\"" && top == "D") open = substr(open, 1, length(open) - 1)
      else if (c == "\"") open = open "D"
      else if (c == "$" && next_c == "(") { open = open "P"; i++ }
      else if (c == "$" && next_c == "{") i++
      else if (c == ")" && top == "P") open = substr(open, 1, length(open) - 1)
      else if (c == "{" && open ~ /D.*D$/ && substr(line, i) ~ /^[{][^"]*(,|[.][.])[^"]*[}]/) {
        print start ":" whole
        break
      }
    }
  }' "$script")
  if [ -n "$found" ]; then
    echo "$script: a brace list in double quotes, inside a command substitution in double quotes, which the bash 3.2 of a Mac expands and bash 5 leaves alone. Write it with no brace and comma, or work the value out on a line of its own first:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# checks runs bash 5, so only a reviewer caught `declare -A`, which a Mac's bash 3.2 lacks (#684).
for script in $scripts; do
  if found=$(grep -nE '(^|[;&|({]|then|do|else)[[:space:]]*((declare|local)[[:space:]]+-[A-Za-z]*A|(mapfile|readarray|coproc)([[:space:]]|$))|\$\{[A-Za-z_0-9]+(\[[^]]*\])?(,|\^)|(^|[[:space:]])(&>>|\|&)' "$script"); then
    echo "$script: a construct that the bash 3.2 of a Mac lacks and bash 5 runs: an associative array (\`declare -A\`, \`local -A\`), \`mapfile\`, \`readarray\`, \`coproc\`, an expansion that changes case with \`,,\` or \`^^\`, \`&>>\` or \`|&\`. Keep a list or a set of pairs in a newline-separated string and read it with grep; change case with tr; write \`>> file 2>&1\` or \`2>&1 |\`:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# checks runs GNU grep, so only a reviewer caught `grep -oP`, which a Mac's BSD grep lacks (#696).
for script in $scripts; do
  if found=$(grep -nE '(^|[;&|({!]|then|do|else|if|while|until)[[:space:]]*((command|exec|[A-Za-z_][A-Za-z_0-9]*=[^[:space:]]*)[[:space:]]+)*(xargs([[:space:]]+(-[^[:space:]]+|[0-9]+))*[[:space:]]+)?grep([[:space:]]+(-[^[:space:]]+|[0-9]+|'"'"'[^'"'"']*'"'"'|"[^"]*"))*[[:space:]]+(-[A-Za-z]*P[A-Za-z]*|--perl-regexp)([[:space:]]|$)' "$script"); then
    echo "$script: a grep called with \`-P\` or \`--perl-regexp\`, which the BSD grep of a Mac lacks and GNU grep runs. Where the pattern looks ahead, use \`grep -E\` with the following character inside the match, and strip that character with sed:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# checks runs GNU sed, and five scenarios of a test failed on a Mac, whose BSD sed does not read \| in a basic regex as "or" (#862).
for script in $scripts; do
  if found=$(grep -nE '(^|[^[:alnum:]_.-])sed([[:space:]]+-[A-DF-Za-qs-z]+)*[[:space:]]+'"'"'[^'"'"']*\\\|' "$script"); then
    echo "$script: a sed basic regex with \`\\|\`, which GNU sed reads as \"or\" and the BSD sed of a Mac does not. Use \`sed -E\` and write \`|\`:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# A header that grows is read on every run that opens the file: scripts once held 1,203 lines of comment to 2,998 of code (#176).
if ! workflows=$(git ls-files --cached --others --exclude-standard '.tinyfactory/workflows/*.yml'); then
  echo "check-factory.sh could not list the workflows with git ls-files, so no header was checked."
  exit 1
fi
for file in $scripts $workflows; do
  case "$file" in .tinyfactory/*) ;; *) continue ;; esac
  # events.sh prints a workflow's first line as what it does.
  needed=0
  case "$file" in .tinyfactory/workflows/*) needed=1 ;; esac
  found=$(awk -v needed="$needed" '
    NR == 1 && /^#!/ { next }
    !/^#/ { exit }
    { n++ }
    n == 1 { if (length($0) > 120) print "its first line is " length($0) " characters"; next }
    n == 2 && /^# Usage:/ { usage = 1; next }
    usage && /^#   / { next }
    { print "line " NR " is neither: " $0; exit }
    END { if (needed && !n) print "it has no opening comment" }
  ' "$file")
  if [ -n "$found" ]; then
    echo "$file: its header is one line of 120 characters or fewer saying what the file does, then only \`# Usage:\` and lines indented under it by three spaces or more. A reason goes on the line it explains, in one line citing its decision:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# A reviewer's tools run only gh and git: the pull request's files sit beside the checkout, and a script run from them would be code nobody has reviewed;
# on #299 both reviewers passed a list that allowed one (#300).
for file in $workflows; do
  [ "$file" = .tinyfactory/workflows/ci.yml ] || continue
  found=$(awk '
    /^  [A-Za-z0-9_-]+:/ { job = $1; sub(/:.*/, "", job) }
    job == "review" && /--allowedTools/ {
      rest = $0
      while (match(rest, /Bash(\([^)]*\))?/)) {
        entry = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
        if (entry !~ /^Bash\((gh|git) /) print "line " NR ", in the job " job ": " entry
      }
    }
  ' "$file")
  if [ -n "$found" ]; then
    echo "$file: a reviewer's tools run no script from the repo. Each Bash entry in the review job's --allowedTools begins \`gh \` or \`git \`:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# A person is given a link to press, and an agent's prompt names the commands the agent runs: ten comments held a command (#691).
for file in $scripts $workflows; do
  case "$file" in .tinyfactory/scripts/* | .tinyfactory/workflows/*) ;; *) continue ;; esac
  found=$(awk '
    /^ *prompt: *[|>]/ { match($0, /^ */); prompt = RLENGTH; in_prompt = 1; next }
    in_prompt && /[^ ]/ { match($0, /^ */); if (RLENGTH <= prompt) in_prompt = 0 }
    in_prompt || /^[ \t]*#/ { next }
    /`gh [a-z]/ { print FNR ":" $0 }
  ' "$file")
  if [ -n "$found" ]; then
    echo "$file: words the factory writes hold a \`gh\` command in backticks, and a person reading on a phone has no terminal. Have the script run it, or link the workflow's page with .tinyfactory/scripts/workflow-page.sh:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# Anyone can raise these five events, so a job one of them starts acts only for a trusted account (#563).
for file in $workflows; do
  found=$(awk -v events="issues|issue_comment|pull_request_review|pull_request_review_comment|pull_request_target" '
    function close_job() {
      if (job == "") return
      if (condition !~ /author_association|github\.repository_owner|claude\[bot\]|github-actions\[bot\]|pull_request\.merged == true/)
        problems = problems "the job " job ": its `if:` names no account the event vouches for\n"
      if (!asks) problems = problems "the job " job ": no step runs .tinyfactory/scripts/trusted.sh\n"
      job = ""
    }
    /^["\047]?on["\047]?:/ {
      listed = 1
      inline = $0
      sub(/^[^:]*:/, "", inline)
      if (inline ~ "(^|[^a-z_])(" events ")([^a-z_]|$)") outsiders = 1
      next
    }
    /^[^ #]/ { listed = 0; if (in_jobs) close_job(); in_jobs = /^jobs:/ }
    listed && $0 ~ "^  (" events "):" { outsiders = 1 }
    !in_jobs { next }
    /^  [A-Za-z0-9_-]+:/ { close_job(); job = $1; sub(/:.*/, "", job); condition = ""; asks = 0; in_condition = 0; next }
    /^    if:/ { condition = $0; in_condition = 1; next }
    in_condition && /^      / { condition = condition " " $0; next }
    { in_condition = 0 }
    !/^ *#/ && /\.tinyfactory\/scripts\/trusted\.sh/ { asks = 1 }
    END { close_job(); if (outsiders) printf "%s", problems }
  ' "$file")
  if [ -n "$found" ]; then
    echo "$file: \`issues\`, \`issue_comment\`, \`pull_request_review\`, \`pull_request_review_comment\` or \`pull_request_target\` starts it, and anyone can raise those. Each job's \`if:\` names the account the event vouches for (\`author_association\`, \`github.repository_owner\`, a bot's full login, or \`pull_request.merged == true\`, which only an account that may write makes true), and a step of it runs \`.tinyfactory/scripts/trusted.sh\`:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done
# The review job installed Claude Code's latest release, so a new release could change a reviewer with no pull request (#807).
# shellcheck disable=SC2086
found=$([ -z "$workflows" ] || awk '
  /^[ \t]*#/ { next }
  /claude\.ai\/install\.sh/ {
    if (match($0, /\| *bash -s -- [0-9]+\.[0-9]+\.[0-9]+/)) { version = substr($0, RSTART, RLENGTH); sub(/.* /, "", version) }
    else version = ""
  }
  /@anthropic-ai\/claude-code/ {
    if (match($0, /@anthropic-ai\/claude-code@[0-9]+\.[0-9]+\.[0-9]+/)) { version = substr($0, RSTART, RLENGTH); sub(/.*@/, "", version) }
    else version = ""
  }
  /claude\.ai\/install\.sh|@anthropic-ai\/claude-code/ {
    line = $0
    sub(/^[ \t]*/, "", line)
    if (version == "") { print "  " FILENAME ":" FNR ": " line; next }
    if (versions !~ "(^| )" version "( |$)") versions = versions (versions == "" ? "" : " ") version
    where = where "  " FILENAME ":" FNR ": " line "\n"
  }
  END { if (versions ~ / /) printf "more than one version: %s\n%s", versions, where }
' $workflows)
if [ -n "$found" ]; then
  echo "Each workflow that installs Claude Code names the version, and every one names the same: \`curl -fsSL https://claude.ai/install.sh | bash -s -- <version>\` or \`npm install -g @anthropic-ai/claude-code@<version>\`:"
  echo "$found"
  failed=1
fi
# A merge keeps both of two items added to a marked list, so a number written by hand would be there twice (#485).
if ! marked=$(git ls-files --cached --others --exclude-standard | git check-attr --stdin merge | sed -n 's/: merge: list$//p'); then
  echo "check-factory.sh could not read from git which files .gitattributes marks as lists, so their lists were not checked."
  exit 1
fi
while IFS= read -r file; do
  [ -f "$file" ] || continue
  if found=$(grep -nE '^[[:space:]]*([02-9]|[0-9]{2,})[.)] ' "$file"); then
    echo "$file: .gitattributes marks it \`merge=list\`, so each item of an ordered list is written \`1.\`, which Markdown numbers in order when it is shown:"
    sed 's/^/  /' <<<"$found"
    failed=1
  fi
done <<<"$marked"
[ "$failed" -eq 0 ] && echo "factory scripts ok: $(wc -w <<<"$scripts" | tr -d ' ') checked"
exit "$failed"
