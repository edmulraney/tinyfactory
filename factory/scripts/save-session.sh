#!/usr/bin/env bash
# Stores an agent's session transcript, or a retro's lesson, on the orphan `sessions` branch (decisions A16).
# Usage: save-session.sh <role> <key> [transcript-file]   for example: save-session.sh esme issue-12 out.json
#        With no such file, it saves the newest session file under $HOME/.claude/projects, and says so.
#        Needs GH_TOKEN (contents: write) and GITHUB_REPOSITORY.
set -uo pipefail

role="$1"; key="$2"; file="${3:-}"

# A session stopped at its job's time limit leaves only the file Claude Code wrote as it ran.
written=""
if [ ! -f "$file" ] && [ "$role" != lesson ]; then
  for candidate in "${HOME:-}"/.claude/projects/*/*.jsonl; do
    [ -f "$candidate" ] || continue
    if [ -z "$written" ] || [ "$candidate" -nt "$written" ]; then written="$candidate"; fi
  done
fi
if [ -n "$written" ]; then
  array=$(mktemp) || { echo "could not save the $role session (no temporary file)"; exit 0; }
  trap 'rm -f "$array"' EXIT
  # One array, as each .json on sessions is read; a killed session can end on half a line, which fromjson? drops.
  jq -Rn '[inputs | fromjson?]' "$written" > "$array" \
    || { echo "could not save the $role session (the session file $written could not be read)"; exit 0; }
  file="$array"
  echo "no transcript was given for $role: saving the session file Claude Code wrote as it ran, $written"
fi
[ -f "$file" ] || { echo "no transcript to save for $role"; exit 0; }

# A copy is scrubbed, as the caller may still read the file it gave (decisions A667a).
clean=$(mktemp) || { echo "could not save the $role session (no temporary file)"; exit 0; }
trap 'rm -f "${array:-}" "$clean"' EXIT
cp "$file" "$clean" && "$(dirname "$0")/scrub-tokens.sh" "$clean" \
  || { echo "could not save the $role session (its tokens could not be scrubbed)"; exit 0; }
file="$clean"

# A file each, so two retros that save a lesson together never edit the same file.
name="$(date -u +%Y%m%dT%H%M%SZ)-$role-run${GITHUB_RUN_ID:-local}.json"

. "$(dirname "$0")/sessions-branch.sh"

# add_transcript <clone>: what push_to_sessions runs in each fresh clone of the branch.
add_transcript() {
  mkdir -p "$1/$key" && cp "$file" "$1/$key/$name"
}

if push_to_sessions "session: $role $key" add_transcript; then
  echo "saved $role session as $key/$name"
else
  echo "could not save the $role session (push kept failing)"
fi
# A lost transcript should not block a merge.
exit 0
