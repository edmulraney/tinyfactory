#!/usr/bin/env bash
# Prints what a diff changes that only the repo's owner may decide, and exits 1 if there is any (decisions M272a).
# Usage: owner-decides.sh   (a unified diff on stdin, as `gh pr diff` or `git diff` prints it)
#        Prints "<kind>: <path>" or "<kind>: <path>: <changed line>", once each. The kinds are "spend or limits",
#        "secrets or permissions", "this rule", "the product's bar" and "the agents' instructions" (CLAUDE.md).
#        A diff it cannot read ends in exit 2, as does a file whose lines it reads when git shows it as binary.
#        It calls nothing but awk and reads no other file: the installer runs it by its git id (decisions W272b).
set -euo pipefail

# shellcheck disable=SC2016
exec awk '
  function flag(kind, what,    key) {
    key = kind ": " what
    if (!(key in seen)) { seen[key] = 1; print key }
    found = 1
  }
  function unread(why) { print "owner-decides.sh: line " NR " of the diff " why > "/dev/stderr"; bad = 1; exit }
  function workflow(path) { return path ~ "^(\\.tinyfactory|\\.github)/workflows/" }
  function whole(path) {
    # Git quotes a path it had to escape, and no rule below would know it.
    if (path ~ /^"/) unread("names a path git had to quote")
    # The gate, who reviews, the approval and the installer. Only the installer writes an installed copy: a pull request runs
    # a workflow it changes there with every secret of the repository.
    if (path ~ "^\\.tinyfactory/scripts/(owner-decides|protected-paths|merge-gate|needs-ryan|approve-merge|only-merged-main)\\.sh$" ||
        path ~ "^\\.tinyfactory/workflows/(install-workflows|approve-merge)\\.yml$" || path ~ "^\\.github/workflows/")
      flag("this rule", path)
    # The scripts that make or store a credential, that a merge runs with one (apply-setup.sh), or that grant a session a write.
    if (path ~ "^\\.claude/skills/bootstrap/scripts/([a-z-]+-(token|key)|(workflow|console|github)-app|preview-access|vercel|board)\\.sh$" ||
        path == ".tinyfactory/scripts/apply-setup.sh" || path ~ "^\\.claude/settings[^/]*\\.json$" ||
        path == ".tinyfactory/scripts/allow-skill-write.sh")
      flag("secrets or permissions", path)
    # These wait for the owner whoever changes them, on any type of ticket (decisions M272e).
    # TASTE.md imports the write skill (decisions H330a).
    if (path ~ "^(TASTE|DESIGN)\\.md$" || path == ".claude/skills/write/SKILL.md" ||
        path ~ "(^|/)(eslint\\.config\\.[a-z]+|tsconfig[^/]*\\.json|vitest\\.config\\.[a-z]+|playwright\\.config\\.[a-z]+|globals\\.css|components\\.json|e2e/test\\.ts)$")
      flag("the product\047s bar", path)
    # What a pull request may cost.
    if (path == ".tinyfactory/budget.txt") flag("spend or limits", path)
    if (path == "CLAUDE.md") flag("the agents\047 instructions", path)
    # What a repository tells strangers about whom the factory acts for (decisions M563y).
    if (path == "SECURITY.md") flag("secrets or permissions", path)
  }
  function changed(text,    low, entry) {
    low = tolower(text)
    gsub(/^[ \t]+|[ \t]+$/, "", text)
    entry = file ": " text
    if (workflow(file)) {
      # The machine that runs a job is billed, or is one the owner keeps (decisions M426).
      if (low ~ /model|effort|max-turns|timeout|runs-on/) flag("spend or limits", entry)
      # How many tickets are built at once (decisions T935a).
      if (low ~ /in_progress_limit/) flag("spend or limits", entry)
      # A permission is also a line of its own under `permissions:`, which a hunk may not show.
      if (low ~ /permission|secrets|private-key|client-id|allowed|tools|bots|mcp|settings/ ||
          low ~ /^[ \t]*[a-z-]+:[ \t]*(read|write|none)[ \t]*(#.*)?$/)
        flag("secrets or permissions", entry)
      # Whose rules a job runs (`ref:`), who the owner is, the scripts that decide, and the jobs and the author
      # a job waits for: the `merge` job waits for the reviews there.
      if (low ~ /(^|[^a-z_])ref:|owner|merge-gate|approve-merge|install-workflows/ ||
          low ~ /^[ \t]*needs:|needs\.[a-z0-9_-]+\.result|user\.login/)
        flag("this rule", entry)
      # Who reviews a pull request is the owner\047s call (#824), and ci.yml names each reviewer it starts.
      if (file == ".tinyfactory/workflows/ci.yml" && low ~ /(^|[^a-z])(adam|ryan)([^a-z]|$)/) flag("this rule", entry)
    }
    if (file == ".tinyfactory/scripts/in-progress.sh" && low ~ /limit/) flag("spend or limits", entry)
    # fix.yml hands its agent the tools this script prints.
    if (file == ".tinyfactory/scripts/begin-fix-round.sh" && low ~ /tools/) flag("secrets or permissions", entry)
  }

  # Lines are counted through each hunk, so a changed line that looks like a header is never read as one.
  old > 0 || new > 0 {
    mark = substr($0, 1, 1)
    if (mark == "\\") next
    if (mark == "-") { old--; changed(substr($0, 2)) }
    else if (mark == "+") { new--; changed(substr($0, 2)) }
    else if (mark == " " || $0 == "") { old--; new-- }
    else unread("is no line of its hunk")
    next
  }
  /^diff --git / {
    file = ""
    # "a/<path> b/<path>": the two halves are one path unless it was renamed, and then the lines below name both.
    rest = substr($0, 12); half = (length(rest) - 5) / 2
    if (rest ~ /^"/) unread("names a path git had to quote")
    if (half == int(half) && substr(rest, 3, half) == substr(rest, half + 6)) { file = substr(rest, 3, half); whole(file) }
    next
  }
  /^(rename|copy) (from|to) / {
    path = $0; sub(/^(rename|copy) (from|to) /, "", path)
    whole(path)
    # A workflow under a new name runs with every permission and secret of the old one.
    if (workflow(path)) flag("secrets or permissions", path)
    if ($2 == "to") file = path
    next
  }
  # Git prints no line of a file it takes for binary (a NUL byte, or `-diff` in .gitattributes), so one whose
  # lines a rule reads would pass unread.
  /^Binary files .* differ$/ {
    if (workflow(file) || file ~ "^\\.tinyfactory/scripts/(in-progress|begin-fix-round)\\.sh$")
      unread("stands for the changed lines of " file ", which git shows as binary")
    next
  }
  /^(---|\+\+\+) / {
    path = substr($0, 5); sub(/\t.*$/, "", path)
    if (path != "/dev/null") { sub(/^[ab]\//, "", path); file = path; whole(file) }
    next
  }
  /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+(,[0-9]+)? @@/ {
    if (file == "") unread("opens a hunk of no file")
    split($2, was, ","); split($3, now, ",")
    old = (2 in was) ? was[2] + 0 : 1
    new = (2 in now) ? now[2] + 0 : 1
    next
  }
  END {
    if (bad) exit 2
    if (old > 0 || new > 0) { print "owner-decides.sh: the diff ends inside a hunk" > "/dev/stderr"; exit 2 }
    exit found ? 1 : 0
  }
'
