#!/usr/bin/env bash
# Shared by the scripts that merge a pull request: retries GitHub calls, and says when a pull request was not merged.
# Usage: . merge-common.sh   (sourced by merge-gate.sh, approve-merge.sh and merge-queue.sh, which set $pr first; revert.sh, first-runs.sh and minutes.sh take only retry; begin-fix-round.sh takes retry and run_log, and merge-group.sh start_merge_group too)

# retry <command> [args]: for a call safe to make twice, never the merge, nor a workflow start that a second would repeat.
# GitHub answers 502 now and then, and the same call a moment later: one stopped the merge of #66 unsaid (#67).
retry() {
  local out try
  for try in 1 2 3 4 5 6; do
    if out=$("$@"); then
      printf '%s\n' "$out"
      return 0
    fi
    [ "$try" -eq 6 ] || sleep 10
  done
  return 1
}

# start_merge_group [try]: starts merge-group.yml, retrying a failed start: a second run only waits behind the first
# and finds what is left. Returns 2, without retrying, when GitHub answers that the
# workflow is disabled.
start_merge_group() {
  local response attempt
  for attempt in 1 2 3 4 5 6; do
    response=$(gh workflow run merge-group.yml ${1:+-f try="$1"} 2>&1 >/dev/null) && return 0
    echo "$response" >&2
    case "$response" in *"disabled workflow"*) return 2 ;; esac
    [ "$attempt" -eq 6 ] || sleep 10
  done
  return 1
}

run_log() {
  [ -z "${GITHUB_RUN_ID:-}" ] || printf ' The log has what GitHub answered: %s/%s/actions/runs/%s' \
    "${GITHUB_SERVER_URL:-https://github.com}" "${GITHUB_REPOSITORY:-}" "$GITHUB_RUN_ID"
}

# notify_not_merged <why> [what a person must do]: comments on the pull request and flags it for the owner; fails when either could not be done.
# The owner took the silent #66 for merged, and started the next ticket on a main that did not hold it (#67).
notify_not_merged() {
  local body failed=0
  # The first line says what a person must do.
  body="${2:-Approve this pull request again: the merge is tried again then.}

Not merged: $1.$(run_log)"
  echo "$body" >&2
  retry gh pr comment "$pr" --body "$body" >/dev/null || { echo "and the pull request could not be notified" >&2; failed=1; }
  retry gh pr edit "$pr" --add-label needs-human >/dev/null || { echo "and needs-human could not be added to it" >&2; failed=1; }
  return "$failed"
}

# not_merged <why>: stops the script as failed, having said why.
not_merged() {
  notify_not_merged "$1" || true
  exit 1
}
