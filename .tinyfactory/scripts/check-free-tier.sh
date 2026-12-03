#!/usr/bin/env bash
# Checks the free-tier log's shape, and that a change to what a workflow runs comes with an entry giving its minutes.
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
  echo "origin/$branch could not be read, so neither a new numbered entry nor a change to a workflow's runs was checked"
fi

failed=0

# A workflow whose runs may bill more needs an entry this change adds giving the Actions minutes before and after: #946
# added three jobs to every `ci` run, quadrupling what a push bills a private repository, and both reviews passed it (#952).
# What decides how often a job runs, one line each: the workflow's `on:`, each job, and each job's `if:` and `strategy:`.
# Each block is joined into its one line, so a line removed from it, such as a `paths:` filter, makes a new line. A job with
# no `if:` prints an empty one, so removing an `if:` is a new line.
runs() {
  awk 'function end_job() {
      if (job != "") { print "if\t" job "\t" condition; if (strategy != "") print "strategy\t" job "\t" strategy }
      job = ""
    }
    function end_on() { if (in_on) print "on\t" on; in_on = 0 }
    { sub(/\r$/, "") }
    /^[ \t]*(#.*)?$/ { next }
    /^[^ ]/ { end_job(); end_on(); in_jobs = 0; key = "" }
    /^on:/ { in_on = 1; on = substr($0, 4); gsub(/^[ \t]+|[ \t]+$/, "", on); next }
    /^jobs:/ { in_jobs = 1; next }
    /^[^ ]/ { next }
    { match($0, /^ +/); depth = RLENGTH; line = substr($0, depth + 1) }
    in_on { on = on " " line; next }
    !in_jobs { next }
    !job_depth { job_depth = depth }
    depth == job_depth {
      end_job(); job = line; sub(/:.*/, "", job); print "job\t" job
      condition = ""; strategy = ""; key = ""; property_depth = 0; next
    }
    !property_depth { property_depth = depth }
    depth == property_depth {
      key = line; sub(/:.*/, "", key)
      value = line; sub(/^[^:]*:[ \t]*/, "", value)
      if (key == "if") condition = value
      else if (key == "strategy") strategy = value
      else key = ""
      next
    }
    key == "if" { condition = condition " " line; next }
    key == "strategy" { strategy = strategy " " line }
    END { end_job(); end_on() }'
}
workflows=.tinyfactory/workflows
if [ -n "$tip" ] && [ -d "$workflows" ]; then
  # Where the branch left main, so a workflow main changed since reads as no change of the branch's. A shallow checkout,
  # as a pull request's merge commit, holds no merge base and compares with main itself.
  base=$(git merge-base HEAD "$tip" 2>/dev/null) || base="$tip"
  changes=""
  for workflow in "$workflows"/*.yml "$workflows"/*.yaml; do
    [ -f "$workflow" ] || continue
    before=$(git show "$base:./$workflow" 2>/dev/null | runs || true)
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      grep -qxF -- "$line" <<<"$before" && continue
      kind="${line%%$'\t'*}"
      job="${line#*$'\t'}"
      job="${job%%$'\t'*}"
      case "$kind" in
        on) change="what starts it changes" ;;
        job) change="the job \"$job\" is added" ;;
        # A new job's `if:` and `strategy:` are said by its being added.
        *) grep -qxF -- "job"$'\t'"$job" <<<"$before" || continue
          change="the $kind: of the job \"$job\" changes" ;;
      esac
      grep -qxF -- "$workflow: $change" <<<"$changes" || changes="$changes"$'\n'"$workflow: $change"
    done < <(runs < "$workflow")
  done
  if [ -n "$changes" ]; then
    # The lines this change adds to the folder: a second entry (#62b) may go in a ticket's file that main holds.
    if ! changed=$(git diff --no-color --unified=0 "$tip" -- "$folder") \
      || ! untracked=$(git ls-files --others --exclude-standard -- "$folder"); then
      echo "$folder: git could not list what this change adds to it, so the changes to a workflow's runs were not checked"
      exit 1
    fi
    while IFS= read -r entry; do
      [ -z "$entry" ] || changed="$changed"$'\n'$(sed 's/^/+/' "$entry")
    done <<<"$untracked"
    if ! grep -qE '^\+- \*\*Numbers, Actions minutes:\*\*.*[0-9]( minutes?)? before.*[0-9]( minutes?)? after' <<<"$changed"; then
      while IFS= read -r change; do
        [ -z "$change" ] || echo "$change, and no entry this change adds in $folder/ gives the Actions minutes a private repository is billed before and after, as $file says"
      done <<<"$changes"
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
