#!/usr/bin/env bash
# Checks that a Markdown file links each decision and free-tier entry it cites, and that each cited row exists.
# Usage: check-citations.sh         (from the repo root)
#        check-citations.sh --fix   writes each missing or wrong link, and fails nothing it could write
set -euo pipefail

fix=0
[ "${1:-}" != --fix ] || fix=1

# A listing that failed is not a repo with no document in it. A new file is listed before it is added: unlisted, it passed lint locally (#464).
# git lists a file in conflict three times, and --fix would write it while reading it again.
if ! documents=$(git -c core.quotePath=false ls-files --cached --others --exclude-standard '*.md' | sort -u); then
  echo "check-citations.sh must be run inside a git repository: it could not list the Markdown files with git ls-files, so nothing was checked."
  exit 1
fi
# git still lists a file deleted in the working tree.
present=""
while IFS= read -r document; do
  [ ! -f "$document" ] || present+="$document"$'\n'
done <<<"$documents"
rows=$(grep -E '^(\.claude/skills/bootstrap/templates/)?(\.tinyfactory|product|architecture)/decisions/[^/]+\.md$' <<<"$present" || true)
entries=$(grep -E '^\.tinyfactory/free-tier/[^/]+\.md$' <<<"$present" || true)
# A script, a workflow or a template cites a row in a comment. git grep exits 1 when no line matches, and -I passes over a binary file.
# A pull request cannot edit an installed workflow, which keeps citing a row its source no longer cites until the merge installs it.
comments=$(git -c core.quotePath=false grep --untracked -n -I -E '(#|//).*decisions [A-Z][1-9]' -- ':!*.md' ':!.github/workflows') || [ $? -eq 1 ] || {
  echo "check-citations.sh could not search the files that are not Markdown with git grep, so nothing was checked."
  exit 1
}

# Each record's rows are read first, then every document, then the comments, from standard input.
# No \b and no {n,m}: any awk runs this.
# shellcheck disable=SC2086
(IFS=$'\n'; ENTRIES="$entries" awk -v fix="$fix" '
  function trim(text) { gsub(/^[ \t]+|[ \t]+$/, "", text); return text }
  function folder_of(path) { return match(path, /\/[^\/]*$/) ? substr(path, 1, RSTART - 1) : "" }
  # The path of `target` as a link in the file `from` writes it, both given from the repo root.
  function relative(from, target,   a, b, depth, parts, i, same, path) {
    depth = split(folder_of(from), a, "/")
    parts = split(target, b, "/")
    same = 0
    while (same < depth && a[same + 1] == b[same + 1]) same++
    path = ""
    for (i = same; i < depth; i++) path = path "../"
    for (i = same + 1; i < parts; i++) path = path b[i] "/"
    return path b[parts]
  }
  # The file that holds what these words cite, or "" when they cite nothing the repo holds.
  function holder(words,   name) {
    if (words in row_file) return row_file[words]
    if (words !~ /^[Ee]ntry #?[1-9][0-9]*[a-z]?$/) return ""
    name = words
    sub(/^[Ee]ntry /, "", name)
    if (name ~ /^#/) { gsub(/[^0-9]/, "", name); name = ".tinyfactory/free-tier/" name ".md" }
    else name = ".tinyfactory/free-tier/entry-" name ".md"
    return name in entry_file ? name : ""
  }
  # A citation of a row that was deleted while its file stayed sends a reader to nothing (#759).
  function report_dangling(where, id) {
    if ((id in row_file) || (id in seed_row)) return
    print where ": " id " is cited, and no decision file holds it"
    dangling++
  }
  # The comment of a line of code, from its first # or // outside quotes that starts the line or follows a space; or "".
  function comment_of(text,   i, c, quote) {
    quote = ""
    for (i = 1; i <= length(text); i++) {
      c = substr(text, i, 1)
      if (quote != "") {
        if (c == "\\" && quote != "\047") i++
        else if (c == quote) quote = ""
      } else if (c == "\"" || c == "\047" || c == "`") quote = c
      else if ((c == "#" || substr(text, i, 2) == "//") && (i == 1 || substr(text, i - 1, 1) ~ /[ \t]/)) return substr(text, i)
    }
    return ""
  }
  # Whether a citation can start after this character, and end before these two: not inside a word, a path or a file name.
  function starts(character) { return character !~ /[A-Za-z0-9_\/.=-]/ }
  function ends(two) { return two !~ /^([A-Za-z0-9_\/-]|\.[A-Za-z0-9]|\]\[)/ }
  # The line with each citation made a link; in a check, the line as it is, and each one reported.
  function linked(line,   out, rest, before, run, close_at, words, target, wanted, file, at) {
    out = ""
    rest = line
    before = ""
    while (rest != "") {
      if (!match(rest, /[`\[A-Ze]/)) { out = out rest; break }
      if (RSTART > 1) {
        out = out substr(rest, 1, RSTART - 1)
        before = substr(rest, RSTART - 1, 1)
        rest = substr(rest, RSTART)
      }
      words = ""
      if (rest ~ /^`/) {
        # A code span, which can hold no link, ends at the next run of as many backticks.
        match(rest, /^`+/)
        run = substr(rest, 1, RLENGTH)
        close_at = index(substr(rest, RLENGTH + 1), run)
        at = close_at ? RLENGTH + close_at + RLENGTH - 1 : RLENGTH
      } else if (match(rest, /^\[[^\]\[]*\]\([^()]*\)/)) {
        at = RLENGTH
        words = substr(rest, 2, index(rest, "](") - 2)
        target = substr(rest, index(rest, "](") + 2, at - index(rest, "](") - 2)
        # An image shows a file of its own.
        file = before == "!" ? "" : holder(words)
        wanted = file == "" ? target : relative(place, file)
        if (file == "" && before != "!" && words ~ /^[A-Z][1-9][0-9]*[a-z]?$/ && target ~ /(^|\/)decisions\/[^\/]+\.md$/)
          report_dangling(FILENAME ":" FNR, words)
        else if (target != wanted) {
          found++
          if (fix) { out = out "[" words "](" wanted ")"; before = ")"; rest = substr(rest, at + 1); continue }
          print FILENAME ":" FNR ": the link of \"" words "\" names " target ", and from this file the file that holds it is " wanted
        } else if (file != "") links++
        words = ""
      } else if (starts(before) && match(rest, /^([A-Z][1-9][0-9]*[a-z]?|[Ee]ntry #?[1-9][0-9]*[a-z]?)/) \
        && ends(substr(rest, RLENGTH + 1, 2)) && holder(substr(rest, 1, RLENGTH)) != "") {
        at = RLENGTH
        words = substr(rest, 1, at)
        wanted = relative(place, holder(words))
        found++
        if (fix) { out = out "[" words "](" wanted ")"; before = ")"; rest = substr(rest, at + 1); continue }
        print FILENAME ":" FNR ": \"" words "\" is not a link: write [" words "](" wanted ")"
      } else at = 1
      out = out substr(rest, 1, at)
      before = substr(rest, at, 1)
      rest = substr(rest, at + 1)
    }
    return out
  }
  function close_file(   i) {
    if (changed) {
      printf "" > current
      for (i = 1; i <= count; i++) print lines[i] > current
      close(current)
      written++
    }
    changed = 0
    count = 0
  }
  BEGIN {
    total = split(ENVIRON["ENTRIES"], names, "\n")
    for (i = 1; i <= total; i++) entry_file[names[i]] = 1
  }
  phase == "rows" {
    sub(/\r$/, "")
    if (!/^\|/ || /^\| ID \|/ || /^\|---/) next
    split($0, cell, "|")
    id = trim(cell[2])
    if (id !~ /^[A-Z][1-9][0-9]*[a-z]?$/) next
    # A row of a seed is a row of each project, and here only a target of citations: the record here may hold its ID too.
    if (FILENAME ~ /^\.claude\//) { seed_row[id] = 1; next }
    if ((id in row_file) && folder_of(row_file[id]) != folder_of(FILENAME)) {
      print FILENAME ":" FNR ": " id " is also a row in " row_file[id] ", so a citation of it could mean either: give one of them another ID"
      bad = 1
    }
    row_file[id] = FILENAME
    next
  }
  # A line git grep printed, "path:line:text".
  phase == "comments" {
    if (!match($0, /:[1-9][0-9]*:/)) next
    where = substr($0, 1, RSTART + RLENGTH - 2)
    text = comment_of(substr($0, RSTART + RLENGTH))
    while (match(text, /decisions [A-Z][1-9][0-9]*[a-z]?(, [A-Z][1-9][0-9]*[a-z]?)*/)) {
      before = RSTART > 1 ? substr(text, RSTART - 1, 1) : ""
      cited = substr(text, RSTART + 10, RLENGTH - 10)
      text = substr(text, RSTART + RLENGTH)
      if (!starts(before) || !ends(substr(text, 1, 2))) continue
      total = split(cited, ids, ", ")
      for (i = 1; i <= total; i++) report_dangling(where, ids[i])
    }
    next
  }
  FNR == 1 {
    close_file()
    current = FILENAME
    fence = 0
    files++
    # A seed is linked from the place scaffold.sh copies it to, the copy a project reads and lints.
    place = FILENAME
    sub(/^\.claude\/skills\/bootstrap\/templates\//, "", place)
    holds_rows = place ~ /^(\.tinyfactory|product|architecture)\/decisions\/[^\/]+\.md$/
  }
  {
    ending = ""
    if (sub(/\r$/, "")) ending = "\r"
    line = $0
    if (line ~ /^[ \t]*(```|~~~)/) fence = !fence
    else if (!fence) {
      start = ""
      # The first cell of a row is the ID it defines, and cites nothing; so is that of a seed copied to a folder of rows.
      if (holds_rows && match(line, /^\|[^|]*\|/)) {
        start = substr(line, 1, RLENGTH - 1)
        line = substr(line, RLENGTH)
      }
      line = start linked(line)
    }
    if (line != $0) changed = 1
    lines[++count] = line ending
  }
  END {
    close_file()
    if (fix && found) print "check-citations.sh linked " found " citations in " written " files"
    else if (found) {
      # A bare ID sent a reader searching 187 files for its row (#531).
      print "A decision or a free-tier entry cited in a Markdown file is a link to the file that holds it. `.tinyfactory/scripts/check-citations.sh --fix` writes each link. A word that only reads like one (\"S3\", the store) goes in a code span."
      bad = 1
    }
    if (dangling) {
      print "A cited decision is a row that a decision file holds. Cite the row that holds the choice now, or delete the citation."
      bad = 1
    }
    if (!bad) print "citations ok: " (links + (fix ? found : 0)) " links in " (files + 0) " Markdown files"
    exit bad
  }' phase=rows $rows phase=documents $present phase=comments - <<<"$comments")
