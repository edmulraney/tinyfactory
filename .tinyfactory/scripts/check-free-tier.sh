#!/usr/bin/env bash
# Checks the free-tier log's shape, and that a job added to a workflow comes with an entry giving its minutes.
# Usage: check-free-tier.sh [file]   (from the repo root; default: .tinyfactory/free-tier.md)
set -euo pipefail

file="${1:-.tinyfactory/free-tier.md}"
if [ ! -f "$file" ]; then
  echo "$file: there is no such file"
  exit 1
fi
folder="${file%.md}"

# main says which numbered entries and jobs are new; it is fetched, as a pull request's `checks` job holds none. When main
# cannot be read, as in a new project before its first push, those two rules are skipped with a note, so scaffold.sh's lint
# passes (#105).
branch="${GITHUB_BASE_REF:-main}"
tip=""
if git rev-parse --git-dir >/dev/null 2>&1 \
  && ! tip=$(git rev-parse --quiet --verify "origin/$branch^{commit}" 2>/dev/null); then
  depth=""
  [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" != true ] || depth="--depth=1"
  # shellcheck disable=SC2086
  git fetch --quiet $depth origin "$branch" 2>/dev/null && tip=$(git rev-parse FETCH_HEAD) || tip=""
fi
# The numbers of the entries main holds, in its own file or the folder: a log that holds none makes all of them new.
held=""
if [ -n "$tip" ]; then
  held=$(git grep -h -o -E '^### [1-9][0-9]*\. ' "$tip" -- "$file" "$folder" 2>/dev/null | tr -cd '0-9\n' || true)
else
  echo "origin/$branch could not be read, so neither a new numbered entry nor a job added to a workflow was checked"
fi

failed=0

# A job added to a workflow needs an entry this change adds giving the Actions minutes before and after: #946 added three
# jobs to every `ci` run, quadrupling what a push bills a private repository, and both reviews passed it (#952).
job_ids() {
  awk '{ sub(/\r$/, "") }
    /^jobs:/ { in_jobs = 1; next }
    /^[^ #]/ { in_jobs = 0 }
    in_jobs && /^ +[A-Za-z0-9_-]+:/ {
      match($0, /^ +/)
      if (!indent) indent = RLENGTH
      if (RLENGTH == indent) { sub(/^ +/, ""); sub(/:.*/, ""); print }
    }'
}
workflows=.tinyfactory/workflows
if [ -n "$tip" ] && [ -d "$workflows" ]; then
  added=""
  for workflow in "$workflows"/*.yml "$workflows"/*.yaml; do
    [ -f "$workflow" ] || continue
    before=$(git show "$tip:./$workflow" 2>/dev/null | job_ids || true)
    for job in $(job_ids < "$workflow"); do
      grep -qxF -- "$job" <<<"$before" || added="$added $workflow:$job"
    done
  done
  if [ -n "$added" ]; then
    # The lines this change adds to the folder: a second entry (#62b) may go in a ticket's file that main holds.
    if ! changed=$(git diff --no-color --unified=0 "$tip" -- "$folder") \
      || ! untracked=$(git ls-files --others --exclude-standard -- "$folder"); then
      echo "$folder: git could not list what this change adds to it, so the jobs added to a workflow were not checked"
      exit 1
    fi
    while IFS= read -r entry; do
      [ -z "$entry" ] || changed="$changed"$'\n'$(sed 's/^/+/' "$entry")
    done <<<"$untracked"
    if ! grep -qE '^\+- \*\*Numbers, Actions minutes:\*\*.*[0-9]( minutes?)? before.*[0-9]( minutes?)? after' <<<"$changed"; then
      for job in $added; do
        echo "${job%:*}: the job \"${job##*:}\" is added, and no entry this change adds in $folder/ gives the Actions minutes a private repository is billed before and after, as $file says"
      done
      failed=1
    fi
  fi
fi
# Tracked by git or not: a file an engineer has just written is checked before it is committed.
set -- "$file"
if [ -d "$folder" ]; then
  for entry in "$folder"/*; do
    if [ -f "$entry" ] && [ ! -s "$entry" ]; then
      # awk never opens an empty file, so it is rejected here.
      echo "$entry: this file is empty, and a file here holds entries or a section of the log"
      failed=1
    elif [ -f "$entry" ] && [[ "$entry" != *.md ]]; then
      echo "$entry: a file here is named \"<name>.md\", and free-tier.sh prints no other, so this one would be left out of the log"
      failed=1
    elif [ -f "$entry" ]; then
      set -- "$@" "$entry"
    elif [ -e "$entry" ]; then
      echo "$entry: only files belong beside the log, and this is no file"
      failed=1
    fi
  done
fi

HELD="$held" awk -v file="$file" -v folder="$folder" -v main_read="${tip:+1}" -v failed="$failed" '
  BEGIN { split(ENVIRON["HELD"], numbers, "\n"); for (i in numbers) on_main[numbers[i]] = 1 }
  function problem(line, text) { print FILENAME ":" line ": " text; bad = 1 }
  # Closes the entry being read; `next_entry` is the name of the one that follows it, if any.
  function close_entry(next_entry) {
    if (entry == "") return
    if (automated > 1) {
      print entry_file ":" start ": entry " entry " has " automated " Automated lines, and an entry has one (a merge often leaves the entry before it without its own)"
      bad = 1
    # Two merges on #86 put an entry in front of the Automated line of the entry before it.
    } else if (automated == 0 || last !~ /^- \*\*Automated:\*\*/) {
      print entry_file ":" start ": entry " entry " does not end with its Automated line" (next_entry == "" ? "" : " (a merge often puts the next entry, " next_entry ", in front of it)")
      bad = 1
    }
    entry = ""
  }
  function open_entry(name) {
    entry = name
    entry_file = FILENAME
    start = FNR
    automated = 0
    last = ""
  }
  function close_file() {
    close_entry("")
    if ((kind == "ticket" || kind == "numbered") && entries == 0) { print previous_file ": this file holds no entry"; bad = 1 }
  }
  { sub(/\r$/, "") }
  FNR == 1 {
    close_file()
    previous_file = FILENAME
    entries = 0
    # A file of the folder is named for what it holds: a ticket, a numbered entry, or a section.
    name = FILENAME == file ? "" : substr(FILENAME, length(folder) + 2)
    owner = name
    gsub(/[^0-9]/, "", owner)
    if (name == "") kind = "frame"
    else if (name ~ /^[1-9][0-9]*\.md$/) kind = "ticket"
    else if (name ~ /^entry-[1-9][0-9]*\.md$/) kind = "numbered"
    else {
      kind = "section"
      if (!($0 in sections) || $0 == "## Log")
        problem(FNR, "a file named for no ticket (\"62.md\") and no numbered entry (\"entry-8.md\") holds a section of the log other than Log, and starts with its heading, as it is in " file)
      else if ($0 in holder) problem(FNR, "the section \"" $0 "\" is already in " holder[$0])
      else holder[$0] = FILENAME
      next
    }
  }

  # The log'"'"'s own file: how an entry is written, then the headings of its sections.
  kind == "frame" {
    if (/^## /) { sections[$0] = 1; in_sections = 1; reported = 0 }
    else if (in_sections && !reported && $0 !~ /^[ \t]*$/) {
      problem(FNR, "this file holds only how an entry is written and the headings of the log, and this line goes in a file of " folder "/: " substr($0, 1, 60))
      reported = 1
    }
    next
  }
  kind == "section" {
    if (/^#+ /) problem(FNR, "a section'"'"'s file holds its one heading, on its first line, and this is another: " substr($0, 1, 60))
    next
  }

  /^#+ / {
    id = ""
    if ($0 ~ (kind == "ticket" ? "^### #[1-9][0-9]*[a-z]?\\. [^ ]" : "^### [1-9][0-9]*\\. [^ ]")) { id = $2; sub(/\.$/, "", id) }
    close_entry(id == "" ? "one with no name" : id)
    if (id == "") {
      if (kind == "ticket") problem(FNR, "a heading in a ticket'"'"'s file is \"### #<ticket>. <title>\", and this is not: " substr($0, 1, 60))
      else problem(FNR, "the heading in " name " is \"### " owner ". <title>\", and this is not: " substr($0, 1, 60))
      open_entry("?")
      next
    }
    count++
    entries++
    number = id
    gsub(/[^0-9]/, "", number)
    if (number != owner && kind == "ticket")
      problem(FNR, "entry " id " is named after ticket #" number ", and " name " holds the entries of ticket #" owner " (#" owner ", or #" owner "a, #" owner "b for several)")
    else if (number != owner)
      problem(FNR, "entry " id " does not belong in " name ", which is named for entry " owner)
    else if (id in used) problem(FNR, "entry " id " is already at " used[id])
    else {
      used[id] = FILENAME ":" FNR
      # An entry main does not hold is named after the ticket that adds it: tickets built together took the same next number (#86).
      if (kind == "numbered" && main_read && !(number in on_main))
        problem(FNR, "entry " number " is new, and a new entry is named after the ticket that adds it: it goes in " folder "/<ticket>.md, headed \"### #<ticket>. <title>\"")
    }
    open_entry(id)
    next
  }

  /^[ \t]*$/ { next }
  entry != "" {
    last = $0
    if ($0 ~ /^- \*\*Automated:\*\*/) automated++
    next
  }
  { problem(FNR, "only entries belong in this file, and this line is in none: " substr($0, 1, 60)) }
  END {
    close_file()
    if (!("## Log" in sections)) { print file ": there is no \"## Log\" section"; bad = 1 }
    if (!bad && !failed) print "free-tier log ok: " (count + 0) " entries"
    exit bad
  }' "$@" || failed=1
exit "$failed"
