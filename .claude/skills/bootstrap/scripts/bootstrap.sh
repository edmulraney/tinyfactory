#!/usr/bin/env bash
# Runs every setup step in order, in the current directory. `npx tinyfactory <name>` makes the folder and runs this.
# Usage: bootstrap.sh [name]   (name defaults to the directory name)
#        Safe to re-run: each step leaves alone what an earlier run finished, so the same command carries on.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
name="${1:-$(basename "$PWD")}"
. "$here/present.sh"

# Each step writes here what it left for the owner, as such a step still exits 0.
SETUP_NEEDS_OWNER=$(mktemp)
# The deploy step writes here the address production answers at, for the closing summary.
SETUP_PRODUCTION=$(mktemp)
export SETUP_NEEDS_OWNER SETUP_PRODUCTION
trap 'rm -f "$SETUP_NEEDS_OWNER" "$SETUP_PRODUCTION"' EXIT

steps=(preflight scaffold purpose github vercel database database-key sign-in preview-access board board-token workflow-app console-app agent-token deploy)
number=0
left=""   # each step that left something for the owner, by name
for step in "${steps[@]}"; do
  number=$((number + 1))
  # The owner may have done by now what an earlier step left. Each such step runs again, quietly and with no terminal
  # to wait at, so the closing list holds only what is still left, and deploy sees whether anything is.
  if [ "$step" = deploy ] && [ -n "$left" ]; then
    : > "$SETUP_NEEDS_OWNER"
    for again in $left; do
      if ! checked=$("$here/$again.sh" "$name" </dev/null 2>&1); then
        printf '%s\n' "$checked" >&2
        mark failed "Setup stopped at $again, checking again what it left for you. Fix what it reports, then run the same command again." >&2
        exit 1
      fi
    done
  fi
  # What is left is kept in one issue, so it outlives the terminal and shows in the console's Needs me.
  if [ "$step" = deploy ]; then
    repo="$(gh api user --jq .login)/$name"
    title="Finish setting up the factory"
    if ! issue=$(gh issue list -R "$repo" --state open --label needs-human --author @me --limit 100 --json number,title \
      --jq ".[] | select(.title == \"$title\") | .number" | head -1); then
      echo "could not read the issues of $repo, so no issue keeps what setup left for you" >&2
    elif [ -s "$SETUP_NEEDS_OWNER" ]; then
      body=$(printf 'Do what each step left for you, then run `.claude/skills/bootstrap/scripts/bootstrap.sh` in the project folder: it checks each again, and closes this issue when nothing is left.\n\n```text\n%s\n```' "$(cat "$SETUP_NEEDS_OWNER")")
      if [ -n "$issue" ]; then gh issue edit "$issue" -R "$repo" --body "$body" >/dev/null
      else gh issue create -R "$repo" --title "$title" --label needs-human --body "$body" >/dev/null; fi \
        || echo "could not keep what setup left for you in an issue on $repo" >&2
    elif [ -n "$issue" ]; then
      gh issue close "$issue" -R "$repo" --reason completed >/dev/null \
        || echo "could not close issue #$issue on $repo, though setup left nothing for you" >&2
    fi
  fi
  heading "[$number/${#steps[@]}] $step"
  # The scaffold ends by proving the project, which takes minutes. A project whose first commit
  # holds the app and the factory's scripts was scaffolded and proven by the run that made the
  # commit. A commit that holds neither, such as a clone with only a README, is no scaffold.
  if [ "$step" = scaffold ] && [ "$(git rev-parse --show-toplevel 2>/dev/null)" = "$(pwd -P)" ] \
    && git cat-file -e HEAD:apps/web/package.json 2>/dev/null && git cat-file -e HEAD:.tinyfactory/scripts 2>/dev/null; then
    mark done "scaffold ok: $name has its first commit already"
    continue
  fi
  before=$(($(wc -c < "$SETUP_NEEDS_OWNER")))
  if ! "$here/$step.sh" "$name"; then
    mark failed "Setup stopped at $step. Fix what it reports, then run the same command again: it carries on from here." >&2
    exit 1
  fi
  [ "$(($(wc -c < "$SETUP_NEEDS_OWNER")))" -eq "$before" ] || left+=" $step"
done

heading "What to do next"
[ ! -s "$SETUP_PRODUCTION" ] || mark done "$name is live: $(cat "$SETUP_PRODUCTION") runs the commit on main"
if [ -s "$SETUP_NEEDS_OWNER" ]; then
  { echo "Do what each step left for you, then run the same command again: it confirms each."; cat "$SETUP_NEEDS_OWNER"; } | owner_block
else
  mark done "bootstrap complete: $name"
  echo "File a ticket, then add the \`ready\` label to it, which starts its build: .tinyfactory/owner-guide.md says how."
fi
