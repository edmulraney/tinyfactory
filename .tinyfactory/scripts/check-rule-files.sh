#!/usr/bin/env bash
# Keeps facts that change by themselves out of rule files and script comments, and keeps rule files short.
# Usage: check-rule-files.sh          (from the repo root) fails a rule file more than a fifth over its budget, and one over
#                                     it that holds more words than it did where the branch left origin/main (or
#                                     origin/$GITHUB_BASE_REF)
#        check-rule-files.sh --over   prints "<words> <budget> <file>" for each rule file over its budget, and checks
#                                     only the list; it needs no git repository
set -euo pipefail

only_over=false
[ "${1:-}" != --over ] || only_over=true

list=".tinyfactory/rule-files.txt"
if [ ! -f "$list" ]; then
  echo "$list: there is no such file, so no rule file was checked"
  exit 1
fi

# Each listing is on a line of its own, so a failed one is not taken for a repo with no files.
unlisted() {
  echo "check-rule-files.sh must be run inside a git repository: it could not list the $1 with git ls-files, so nothing was checked."
  exit 1
}
skills=""; scripts=""
if [ "$only_over" = false ]; then
  # A new file is listed before it is added: unlisted, it passed lint locally (#464).
  skills=$(git ls-files --cached --others --exclude-standard '.claude/skills/*/SKILL.md') || unlisted "skills"
  # The tests' own files are left out: their comments describe made-up tickets.
  scripts=$(git ls-files --cached --others --exclude-standard '.tinyfactory/scripts/*.sh' '.claude/skills/bootstrap/scripts/*.sh') || unlisted "scripts"
fi

# The commit this change began from, looked for only once a file is over its budget. A pull request's checkout holds
# no main, so it is fetched, and --depth would cut a full clone short. A new project has no origin until its first push.
branch="${GITHUB_BASE_REF:-main}"
began_from() {
  local tip depth=""
  if ! tip=$(git rev-parse --quiet --verify "origin/$branch^{commit}" 2>/dev/null); then
    [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" != true ] || depth="--depth=1"
    # shellcheck disable=SC2086
    git fetch --quiet $depth origin "$branch" 2>/dev/null && tip=$(git rev-parse FETCH_HEAD) || return 1
  fi
  # A checkout two commits deep finds none once main has moved, and main as it is now would charge it with every merge since.
  git merge-base HEAD "$tip" 2>/dev/null
}
looked=false
base=""

failed=0
rule_files=""
number=0
while IFS= read -r line || [ -n "$line" ]; do
  number=$((number + 1))
  line=${line%$'\r'}
  case "$line" in '' | '#'*) continue ;; esac
  budget=${line%% *}
  file=${line#* }
  case "$budget" in
    '' | *[!0-9]*)
      echo "$list:$number: a line is \"<words> <path>\", and this is not: $line"
      failed=1
      continue
      ;;
  esac
  if [ ! -f "$file" ]; then
    # A private repository has no SECURITY.md, and one with no interface no DESIGN.md.
    case "$file" in SECURITY.md | DESIGN.md) continue ;; esac
    echo "$list:$number: $file is not a file: take the line out, or correct its path"
    failed=1
    continue
  fi
  rule_files+="$file"$'\n'
  words=$(wc -w < "$file" | tr -d ' ')
  [ "$words" -gt "$budget" ] || continue
  if [ "$only_over" = true ]; then
    echo "$words $budget $file"
    continue
  fi
  # More than a fifth over fails, whatever the change did to the file.
  if [ $((words * 5)) -gt $((budget * 6)) ]; then
    echo "$file: it holds $words words and its budget is $budget, and lint fails a file more than a fifth over its budget. Cut it: a line stays only when an agent needs it to do its work well, to avoid a mistake or to save tokens (the write skill, pattern 1)"
    failed=1
    continue
  fi
  [ "$looked" = true ] || { base=$(began_from) || base=""; looked=true; }
  if [ -z "$base" ]; then
    echo "$file: it holds $words words and its budget is $budget. Where this change left origin/$branch could not be found, so whether it lengthened the file is not known, and this fails nothing"
    continue
  fi
  before=0
  if git rev-parse --quiet --verify "$base:$file" >/dev/null; then
    before=$(git cat-file blob "$base:$file" | wc -w | tr -d ' ') \
      || { echo "$file could not be read from ${base:0:7}, where this change began, so whether this change lengthened it is not known"; exit 1; }
  fi
  # A file this change lengthened past its budget fails (decision H912).
  if [ "$words" -gt "$before" ]; then
    echo "$file: it holds $words words and its budget is $budget, and this change lengthened it from $before words. Cut it to its budget: a line stays only when an agent needs it to do its work well, to avoid a mistake or to save tokens (the write skill, pattern 1)"
    failed=1
  else
    echo "$file: it holds $words words and its budget is $budget. This fails nothing, as this change does not lengthen it: once the pull request merges, the factory files a ticket that cuts a file more than a tenth over its budget"
  fi
done < "$list"
[ "$only_over" = false ] || exit "$failed"

while IFS= read -r skill; do
  [ -n "$skill" ] || continue
  if ! grep -qxF "$skill" <<<"$rule_files"; then
    echo "$skill: $list does not name it. Add a line with its word budget: every skill is a rule file"
    failed=1
  fi
done <<<"$skills"

# Of a script, only the comments. For any awk: no \b, no {n,m}, and a lowered copy of the line.
scan() {
  local comments_only="$1"
  shift
  awk -v comments_only="$comments_only" '
    # Says what was found and the words themselves, trimmed of the character either side that
    # only marked where they begin and end.
    function found(what, line, pattern) {
      if (!match(line, pattern)) return
      words = substr(line, RSTART, RLENGTH)
      gsub(/^[^#A-Za-z0-9]+|[^A-Za-z0-9]+$/, "", words)
      print FILENAME ":" FNR ": " what ": \"" words "\""
      bad = 1
    }
    BEGIN {
      months = "(January|February|March|April|May|June|July|August|September|October|November|December)"
      states = "(open|closed|merged|unmerged|deployed|shipped|done|in progress|in-progress|in flight|in review)"
      phrases = "(currently|so far|not yet)"
    }
    { sub(/\r$/, "") }
    comments_only && !/^[ \t]*#/ { next }
    # A skill once held the state of each ticket, and it was wrong by the next merge (#153).
    {
      lower = tolower($0)
      found("the state of a ticket beside its number", lower, "#[0-9]+[,:]? ?[(]?(is |was |still |now )*" states "([^a-z]|$)")
      found("the state of a ticket beside its number", lower, "(^|[^a-z])" states " (ticket |issue |pull request |pr )?#[0-9]+")
      found("a date", $0, "(^|[^0-9])[0-9][0-9]?(st|nd|rd|th)? " months "([^a-z]|$)")
      found("a date", $0, "(^|[^A-Za-z])" months " [0-9]+")
      found("a date", $0, "(^|[^0-9])20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]([^0-9]|$)")
      found("a phrase that is true only for now", lower, "(^|[^a-z])" phrases "([^a-z]|$)")
    }
    END { exit bad }' "$@"
}

report=""
if [ -n "$rule_files" ]; then
  # shellcheck disable=SC2086
  report=$(IFS=$'\n'; scan 0 $rule_files) || failed=1
fi
if [ -n "$scripts" ]; then
  # shellcheck disable=SC2086
  comments=$(scan 1 $scripts) || failed=1
  report+=${report:+${comments:+$'\n'}}$comments
fi
if [ -n "$report" ]; then
  printf '%s\n' "$report"
  echo "Each of these is true only for now, and is wrong once a ticket merges or the day passes. A rule file holds what stays true until someone edits it (TASTE.md): write the rule, and leave what happened to the ticket, the pull request or a free-tier entry."
fi
[ "$failed" -eq 0 ] && echo "rule files ok: $(grep -c . <<<"$rule_files") files and the comments of $(wc -w <<<"$scripts" | tr -d ' ') scripts"
exit "$failed"
