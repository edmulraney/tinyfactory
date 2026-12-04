#!/usr/bin/env bash
# Fails when a pinned action's commit is not in its repository, or is not the commit behind the tag its comment names.
# Usage: check-action-pins.sh   (from the repo root; GH_TOKEN, GITHUB_TOKEN or a `gh` login lets zizmor ask GitHub)
set -euo pipefail

# Where zizmor is not installed, ci checks the pins.
if ! command -v zizmor >/dev/null; then
  echo "zizmor is not installed; no pinned action was checked against its repository"
  exit 0
fi
if ! files=$(git ls-files --cached --others --exclude-standard '.tinyfactory/workflows/*.yml' '.github/actions/*/action.yml'); then
  echo "check-action-pins.sh must be run inside a git repository: it could not list the workflows and actions with git ls-files, so no pin was checked."
  exit 1
fi
if [ -z "$files" ]; then
  echo "no workflow or action to check"
  exit 0
fi
# Without a token zizmor would skip both audits and pass.
token=${GH_TOKEN:-${GITHUB_TOKEN:-}}
if [ -z "$token" ] && command -v gh >/dev/null; then
  token=$(gh auth token 2>/dev/null || true)
fi
if [ -z "$token" ]; then
  echo "check-action-pins.sh needs a GitHub token to ask GitHub where each pinned commit comes from: set GH_TOKEN or GITHUB_TOKEN, or log in to the GitHub CLI. No pin was checked."
  exit 1
fi

errors=$(mktemp)
trap 'rm -f "$errors"' EXIT
status=0
# No configuration or ignore comment in the repo can switch the two audits off.
# shellcheck disable=SC2086
report=$(GH_TOKEN="$token" zizmor --format=json --no-config --no-ignores $files 2>"$errors") || status=$?
# zizmor exits 0 with no finding and 10 to 14 with one; any other code is an error, such as GitHub out of reach.
case "$status" in
  0 | 1[0-4]) ;;
  *)
    cat "$errors"
    echo "zizmor failed (exit $status) before it could check every pinned action against GitHub, so no pin was checked. Its message is above."
    exit 1
    ;;
esac
if ! found=$(jq -r '
  .[] | select(.ident == "impostor-commit" or .ident == "ref-version-mismatch")
  | ((first(.locations[] | select(.symbolic.kind == "Primary")) // .locations[0])) as $at
  | "  \($at.symbolic.key.Local.verbatim_path):\($at.concrete.location.start_point.row + 1): \(.ident): \(.desc): \($at.concrete.feature | rtrimstr("\n"))"
' <<<"$report"); then
  echo "check-action-pins.sh could not read zizmor's report, so no pin was checked."
  exit 1
fi
if [ -n "$found" ]; then
  echo "A pinned action's commit is not in the action's repository, or is not the commit behind the tag its comment names. Pin the commit the tag points at, and name that tag in the comment (decisions S668a):"
  echo "$found"
  exit 1
fi
# A new pin of claude-code-action brings the Claude Code it installs, and a workflow's own install left behind would give
# builders and reviewers different releases (#850).
# shellcheck disable=SC2086
code=$(grep -vhE '^[[:space:]]*#' $files || true)
pins=$(grep -oE 'anthropics/claude-code-action@[0-9a-f]{40}' <<<"$code" | sort -u || true)
installs=$(grep -oE 'install\.sh \| bash -s -- [0-9]+\.[0-9]+\.[0-9]+|@anthropic-ai/claude-code@[0-9]+\.[0-9]+\.[0-9]+' <<<"$code" \
  | grep -oE '[0-9]+\.[0-9]+\.[0-9]+$' | sort -u || true)
for pin in $pins; do
  [ -n "$installs" ] || break
  commit=${pin#*@}
  if ! source=$(GH_TOKEN="$token" gh api -H 'Accept: application/vnd.github.raw' "repos/anthropics/claude-code-action/contents/src/entrypoints/run.ts?ref=$commit"); then
    echo "Could not read from GitHub which Claude Code claude-code-action@$commit installs, so the workflows' own installs of Claude Code were not checked against it."
    exit 1
  fi
  version=$(sed -nE 's/.*claudeCodeVersion = "([0-9]+\.[0-9]+\.[0-9]+)".*/\1/p' <<<"$source" | head -n 1)
  if [ -z "$version" ]; then
    echo "src/entrypoints/run.ts of claude-code-action@$commit names no claudeCodeVersion, so the workflows' own installs of Claude Code were not checked against it. Read the version from where that commit names it."
    exit 1
  fi
  if other=$(grep -vxF "$version" <<<"$installs"); then
    echo "claude-code-action@$commit installs Claude Code $version, and a workflow installs $(paste -sd ' ' - <<<"$other") itself. Install $version, so that every session runs the same release."
    exit 1
  fi
done
echo "action pins ok: $(wc -w <<<"$files" | tr -d ' ') files checked"
