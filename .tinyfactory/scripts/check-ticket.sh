#!/usr/bin/env bash
# Checks that an issue follows its ticket template: prints one line per problem and exits 1 if any.
# Usage: check-ticket.sh <issue-number>   (needs GH_TOKEN or a gh login, inside the repo)
#        check-ticket.sh --draft <type> <title> <body-file>   checks a ticket before it is filed, and calls nothing
set -euo pipefail

if [ "$1" = --draft ]; then
  usage="Usage: check-ticket.sh --draft <type> <title> <body-file>"
  [ -f "${4:?$usage}" ] || { echo "$4 is not a file, so the draft was not checked." >&2; exit 2; }
  # A draft has no opening time, so the limit on "Change" counts it.
  json=$(jq -n --arg type "$2" --arg title "$3" --rawfile body "$4" '{title: $title, body: $body, labels: [{name: $type}]}')
else
  json=$(gh issue view "$1" --json title,body,labels,createdAt)
fi
title=$(jq -r '.title // ""' <<<"$json")
body=$(jq -r '.body // ""' <<<"$json" | tr -d '\r')
labels=" $(jq -r '[.labels[].name] | join(" ")' <<<"$json") "
created=$(jq -r '.createdAt // ""' <<<"$json")
# A ticket opened before the limit began is not counted; UTC times compare as text.
# Tickets once averaged 513 words, and an engineer reads every word of the one it builds (#173).
change_limit=120
limit_began="2026-11-18T00:00:00Z"

# Whether the first word is an imperative verb, and whether it says what changes, is for a reader.
problems=0
title_problem() { echo "- The title \"$title\" $1"; problems=1; }
if [ "${#title}" -gt 60 ]; then
  title_problem "is ${#title} characters long, and the limit is 60. Name the change in one clause; the reason belongs in the body."
fi

# A proof ticket is never built, so the gate rejects it without asking for a type.
case "$labels" in
  *" proof "*) echo "- A ticket labelled \`proof\` has nothing to build. Close it once the run it names has been seen."; exit 1 ;;
esac

# Exactly one type: it picks the template here and the engineer in the build.
types=(initiative bug tweak chore research factory)
found=()
for type in "${types[@]}"; do
  case "$labels" in *" $type "*) found+=("$type") ;; esac
done
all=$(printf '%s, ' "${types[@]}"); all=${all%, }
if [ "${#found[@]}" -eq 0 ]; then
  echo "- No ticket type. Add one of the labels: $all."
  exit 1
fi
if [ "${#found[@]}" -gt 1 ]; then
  carried=$(printf '%s, ' "${found[@]}"); carried=${carried%, }
  echo "- More than one ticket type: $carried. Keep one of the labels: $all."
  exit 1
fi
case "${found[0]}" in
  initiative) required=("Problem" "Hypothesis" "Success metric" "Scope" "Acceptance criteria" "Docs to update") ;;
  bug)        required=("What happens" "What should happen" "Steps to reproduce" "Acceptance criteria" "Docs to update") ;;
  tweak)      required=("Change" "Acceptance criteria" "Docs to update") ;;
  # No behaviour changes, so there is nothing new to accept: the existing tests are the proof.
  chore)      required=("Change" "Docs to update") ;;
  # Its output is files in product/, which check-research.sh checks as "Checks" says.
  research)   required=("Question" "What to read" "Output" "Checks") ;;
  # A change to the factory itself cannot be tested through the app; it says how it will be proven.
  factory)    required=("Change" "How we will know it works") ;;
esac
# A ticket that changes what a person sees lists each screen's states: a state no ticket owned shipped a dead end (#575).
# One opened before the rule is not asked.
states_began="2026-11-22T00:00:00Z"
states=false
case "${found[0]}" in
  initiative|bug|tweak) if [[ -z "$created" || ! "$created" < "$states_began" ]]; then states=true; required+=("States"); fi ;;
esac

# Text under a "## Heading", up to the next heading, without template comments or blank lines.
section() {
  awk -v h="## $1" '$0 == h {on = 1; next} /^## / {on = 0} on' <<<"$body" \
    | sed 's/<!--.*-->//g' | grep -v '^[[:space:]]*$' || true
}

# A ticket that does not follow its template is rejected before a build.
for heading in "${required[@]}"; do
  if [ -z "$(section "$heading")" ]; then
    echo "- Section \"## $heading\" is missing or empty."
    problems=1
  fi
done
# A ticket with no opening time is counted: a missing answer must not read as an old ticket.
words=$(section "Change" | wc -w | tr -d ' ')
if [[ " ${required[*]} " == *" Change "* && "$words" -gt "$change_limit" ]] \
  && [[ -z "$created" || ! "$created" < "$limit_began" ]]; then
  echo "- Section \"## Change\" is $words words long, and the limit is $change_limit. State the change and its reason; evidence is a link to the run or pull request, not the story of it."
  problems=1
fi
if [[ " ${required[*]} " == *" Acceptance criteria "* ]] && ! section "Acceptance criteria" | grep -qE 'AC[0-9]+'; then
  echo "- No numbered acceptance criteria. Write each as \"- **AC1:** Given …, when …, then …\"."
  problems=1
fi
# Each row names a criterion the ticket has, or says "unchanged".
rows=$(section "States")
if $states && [ -n "$rows" ] && ! [[ "$rows" =~ ^[[:space:]]*[Nn]o\ screen\.?[[:space:]]*$ ]]; then
  row_format='Write each as "- <screen>, <state>: <what the person sees> (AC1)" or "- <screen>, <state>: unchanged", or the one line "No screen".'
  criteria=$(section "Acceptance criteria" | grep -oE 'AC[0-9]+' || true)
  while read -r row; do
    if [[ "$row" != "- "* ]]; then
      echo "- The line \"$row\" under \"## States\" is not a row. $row_format"
      problems=1
      continue
    fi
    cited=$(grep -oE 'AC[0-9]+' <<<"$row" | sort -u || true)
    if [ -z "$cited" ] && ! grep -qiw 'unchanged' <<<"$row"; then
      echo "- The row \"$row\" under \"## States\" names no criterion and does not say \"unchanged\". $row_format"
      problems=1
    fi
    for id in $cited; do
      grep -qxF "$id" <<<"$criteria" && continue
      echo "- The row \"$row\" under \"## States\" names $id, and the ticket has no criterion $id."
      problems=1
    done
  done <<<"$rows"
fi
# A ticket that check-research.sh would reject after the build is rejected here, before it.
if [[ " ${required[*]} " == *" Checks "* ]] && [ -n "$(section "Checks")" ]; then
  checks=$(section "Checks" | grep -E '^- ' || true)
  if [ -z "$checks" ]; then
    echo "- No check a script can run. Write each as \"- 5 files \`product/research/*-profile.md\`, each with \`## Sources\`\": a path under product/ in backticks, then each line the files must hold."
    problems=1
  elif ! research_problems=$("$(dirname "$0")/check-research.sh" --runnable <<<"$checks"); then
    [ -n "$research_problems" ] || research_problems="The lines under \"## Checks\" could not be judged: check-research.sh failed."
    sed 's/^/- /' <<<"$research_problems"
    problems=1
  fi
fi
# A word is named as a label in backticks beside "label" or "labelled", alone or in a list, or after --label or --add-label.
word='[A-Za-z0-9][A-Za-z0-9-]*'
more="((,|,? (or|and)) \`$word\`)"
list="\`$word\`$more*"
text=$(sed 's/<!--.*-->//g' <<<"$body")
named=$({
  # "labels" after one name is a verb, as in "`implement` labels the ticket".
  grep -oiE "label(s|led)? $list|$list label($|[^[:alpha:]])|\`$word\`$more+ labels" <<<"$text" | grep -oE "\`$word\`" | tr -d '`'
  grep -oE -- "--(add-)?label[ =][\"']?$word(,$word)*" <<<"$text" | sed "s/^--[a-z-]*[ =][\"']\{0,1\}//" | tr ',' '\n'
} | sort -u || true)
if [ -n "$named" ]; then
  # A copy of the scripts set aside outside the repo reads the labels of the repo it is run in.
  labels_script=.claude/skills/bootstrap/scripts/labels.sh
  for repo in "$(dirname "$0")/../.." .; do
    [ ! -f "$repo/$labels_script" ] || break
  done
  existing=$(sed -n 's/^gh label create \([^ ]*\) .*/\1/p' "$repo/$labels_script" 2>/dev/null || true)
  [ -n "$existing" ] || { echo "Could not read the factory's labels from $labels_script, so the ticket was not checked." >&2; exit 2; }
  any=$(paste -sd '|' - <<<"$existing")
  # A ticket asked for a new label that meant what `bug` already does (#576).
  while read -r label; do
    grep -qxF -- "$label" <<<"$existing" && continue
    grep -qE "^New label: \`?$label\`?\. \`?($any)\`? cannot serve because [^[:space:]]" <<<"$text" && continue
    echo "- The ticket names the label \`$label\`, which the factory does not have. Its labels are: $(paste -sd ',' - <<<"$existing" | sed 's/,/, /g'). Use one of them, or add the line \"New label: $label. <existing label> cannot serve because <reason>\"."
    problems=1
  done <<<"$named"
fi
# A build writes under .claude/ only to a path its ticket names (allow-skill-write.sh), and #737 and #763 named their
# files only as "the seed's `outboundCall`" and "the `operate` skill", so their builds could change nothing.
# Only those two forms count: the bare words "skill" and "template" also name files outside .claude/, and a revert
# ticket's fenced test output, which nobody writes, may hold any word. A folder's path allows no write, so a file's counts.
prose=$(awk '/^```/ {fenced = !fenced; next} !fenced' <<<"$text")
if [ "${found[0]}" = factory ] \
  && { grep -qiE '`[A-Za-z0-9_-]+` skills?([^[:alnum:]]|$)|skills? `[A-Za-z0-9_-]+`' <<<"$prose" \
    || sed 's/`[^`]*`//g' <<<"$prose" | grep -qiw seed; } \
  && ! grep -qE '\.claude/skills/[A-Za-z0-9_./-]*[A-Za-z0-9_-]\.[A-Za-z0-9]+' <<<"$text"; then
  echo "- The ticket names a skill or the seed, and no file's path under \`.claude/skills/\`. A build may write there only to a path its ticket names. Name each file to change by its path, such as \`.claude/skills/operate/SKILL.md\`."
  problems=1
fi
exit "$problems"
