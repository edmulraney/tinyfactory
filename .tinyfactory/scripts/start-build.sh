#!/usr/bin/env bash
# Decides, in implement.yml, whether a ticket's build may start: a trusted account opened it, and a slot is free.
# Usage: start-build.sh <issue-number>
#        Needs GH_TOKEN (issues: write; pull requests and contents: read) and GITHUB_REPOSITORY.
#        GITHUB_EVENT_NAME, which a workflow sets, says whether the ticket's label or another workflow started the run.
set -euo pipefail

issue="${1:?Usage: start-build.sh <issue-number>}"
script_dir="$(cd "$(dirname "$0")" && pwd)"
outputs="${GITHUB_OUTPUT:-/dev/null}"

# skip exits 0: the workflow runs no later step and ends green, so it starts no retro.
skip() { echo "start=false" >> "$outputs"; echo "not started: $1"; exit 0; }
die() { echo "start=false" >> "$outputs"; echo "$1" >&2; exit 1; }

# The number goes into calls and a pattern, so anything else fails here.
[[ "$issue" =~ ^[0-9]+$ ]] || die "\"$issue\" is not an issue number."

# others <list>: how many of its lines are another ticket's.
others() { grep -v "^$issue " <<<"$1" | grep -c . || true; }

# no_free_slot <list>: prints why no slot is free for this ticket, as `in-progress.sh full` does, or nothing when one is.
no_free_slot() { { grep -v "^$issue " <<<"$1" || true; } | "$script_dir/in-progress.sh" full; }

# full <what no_free_slot printed> <note>: tells the ticket what is at its limit, and what holds each slot.
full() {
  local body
  # A ticket the waiting were started from was told when it was labelled.
  [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ] || return 0
  body="Waiting: $(sed -n 1p <<<"$1"), and that is the most the factory allows at once.

$(sed -n '3,$p' <<<"$1" | sed -E 's/^[0-9-]+ /- /')

This ticket keeps the \`ready\` label, and its build starts when $(sed -n 2p <<<"$1").$2"
  gh issue comment "$issue" --body "$body" >/dev/null
}

# A run whose ticket no longer carries ready was overtaken by another start of it.
labels=$(gh issue view "$issue" --json labels --jq '[.labels[].name] | join(" ")') \
  || die "Issue #$issue was not started: its labels could not be read from GitHub. It keeps the ready label; take it off and add it again to start the build."
case " $labels " in
  *" ready "*) ;;
  *) skip "issue #$issue does not carry ready: another run started its build, or the label was taken off" ;;
esac

# A ticket's text stays its author's to edit, so none is built that an account the factory does not act for opened.
author=$(gh api "repos/{owner}/{repo}/issues/$issue" --jq '.user.login // ""') \
  || die "Issue #$issue was not started: who opened it could not be read from GitHub. It keeps the ready label; take it off and add it again to start the build."
trusted=0
"$script_dir/trusted.sh" "$author" || trusted=$?
if [ "$trusted" -eq 1 ]; then
  by="\`$author\`"
  [ -n "$author" ] || by="an account GitHub no longer names"
  # The first line says what a person must do. ready comes off, or start-waiting.sh would start it again.
  gh issue comment "$issue" --body "File this ticket again from an account that may write to this repository, if it is to be built.

Not started: $by opened this ticket and may not write to this repository. A ticket's text stays its author's to change, so the factory builds only a ticket opened by an account that may write here, or by the factory itself. The \`ready\` label was taken off." >/dev/null \
    && gh issue edit "$issue" --remove-label ready --add-label needs-human >/dev/null \
    || die "Issue #$issue was not started, because an account that may not write to this repository opened it, but it could not be notified and flagged for a person. It may still carry the ready label."
  skip "issue #$issue was opened by ${author:-an account GitHub no longer names}, who may not write to this repository: it was notified and flagged for a person"
fi
[ "$trusted" -eq 0 ] \
  || die "Issue #$issue was not started: whether $author, who opened it, may write to this repository is not known. It keeps the ready label; take it off and add it again to start the build."

in_progress=$("$script_dir/in-progress.sh") \
  || die "Issue #$issue was not started: what is in progress could not be read from GitHub. It keeps the ready label; take it off and add it again to start the build."

# A draft left unfinished is the work this build carries on from.
if grep "^$issue " <<<"$in_progress" | grep -qv "left unfinished)$"; then
  # The label may be one no build holds, so the ticket is told how to free it.
  if grep -q "^$issue .*(being built" <<<"$in_progress"; then
    gh issue comment "$issue" --body "Not started again: this ticket is labelled \`in-progress\`, so a build of it is running, or one ended without releasing its slot. If no build of it is running, take \`in-progress\` off and add the \`ready\` label again." >/dev/null \
      || die "Issue #$issue is already in progress and was not started again, but it could not be notified. It keeps the ready label."
  fi
  # Left on, ready queued a second build behind the first (#69).
  gh issue edit "$issue" --remove-label ready >/dev/null \
    || die "Issue #$issue is already in progress and was not started again, but the ready label could not be taken off it."
  skip "issue #$issue is already in progress: $(grep "^$issue " <<<"$in_progress" | cut -d' ' -f2-)"
fi

# ready stays on, and start-waiting.sh starts the ticket when a slot frees.
taken=$(no_free_slot "$in_progress")
if [ -n "$taken" ]; then
  why=$(sed -n 1p <<<"$taken")
  full "$taken" "" \
    || die "Issue #$issue waits, because $why, but it could not be notified. It keeps the ready label, and is started when a slot frees."
  skip "$why, so issue #$issue waits with ready until a slot frees"
fi

# No build starts while the Claude usage limit is reached: ready stays on, and usage-limit.sh starts the ticket.
limit=$("$script_dir/usage-limit.sh" check) \
  || die "Issue #$issue was not started: whether the Claude usage limit is reached could not be read from GitHub. It keeps the ready label; take it off and add it again to start the build."
if [ -n "$limit" ]; then
  if [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]; then
    resume_page=$("$script_dir/workflow-page.sh" resume.yml)
    gh issue comment "$issue" --body "Waiting: the Claude usage limit covers the whole account, and no agent starts until it resets on $limit. This ticket keeps the \`ready\` label, and its build starts after that. If the limit was lifted sooner, start everything that waits at once on $resume_page." >/dev/null \
      || die "Issue #$issue waits, because the Claude usage limit is reached until $limit, but it could not be notified. It keeps the ready label, and is started after the limit resets."
  fi
  skip "the Claude usage limit is reached until $limit, so issue #$issue waits with ready"
fi

# A free slot goes to the first ticket in the queue, and a newly labelled one takes it only in its turn.
if [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]; then
  turn=0
  "$script_dir/start-waiting.sh" "$issue" || turn=$?
  if [ "$turn" -eq 3 ]; then
    gh issue comment "$issue" --body "Waiting: a slot was free, and it went to a ticket ahead of this one in the queue. This ticket keeps the \`ready\` label, and its build starts when a slot frees." >/dev/null \
      || die "Issue #$issue waits, because the free slot went to a ticket ahead of it in the queue, but it could not be notified. It keeps the ready label, and is started when a slot frees."
    skip "the free slot went to a ticket ahead of it in the queue, so issue #$issue waits with ready until a slot frees"
  fi
  # start-waiting.sh told the ticket which one.
  [ "$turn" -ne 4 ] || skip "issue #$issue comes after a ticket that is still open, so it waits with ready until that ticket closes"
  [ "$turn" -eq 0 ] \
    || die "Issue #$issue was not started: start-waiting.sh could not settle its turn in the queue, for the reason it gives above. It keeps the ready label; take it off and add it again to start the build."
fi

# gh rejects an edit naming a label the repo does not have, so proposal is named only for a ticket that carries it.
# Each is expanded as ${name[@]+"${name[@]}"}: a Mac's bash 3.2 takes an empty array for an unset variable under `set -u`.
accepted=() unaccepted=()
[[ " $labels " != *" proposal "* ]] || { accepted=(--remove-label proposal); unaccepted=(--add-label proposal); }

# needs-human comes off, so that after the engineer's step it means this build stopped on purpose.
gh issue edit "$issue" --remove-label ready --remove-label needs-human ${accepted[@]+"${accepted[@]}"} --add-label in-progress >/dev/null \
  || die "Issue #$issue was not started: it could not be labelled in-progress."

# From here the ticket holds a slot, and every ending but a start releases it.
release_slot() {
  gh issue edit "$issue" --remove-label in-progress ${unaccepted[@]+"${unaccepted[@]}"} >/dev/null \
    || die "Issue #$issue was not started ($1), and in-progress could not be taken off it: it holds a slot with no build until the label is removed by hand."
}

# Tickets labelled at the same moment each now see the other.
in_progress_now=$("$script_dir/in-progress.sh") || {
  release_slot "what is in progress could not be read from GitHub a second time"
  die "Issue #$issue was not started: what is in progress could not be read from GitHub a second time. Its slot was released; add the ready label again to start the build."
}
taken=$(no_free_slot "$in_progress_now")
if [ -n "$taken" ]; then
  # GitHub lists the newest first: a ticket labelled in-progress after this one steps back before it does.
  later=$(gh api "repos/{owner}/{repo}/issues/events?per_page=100" \
      --jq "[.[] | select(.event == \"labeled\" and .label.name == \"in-progress\") | .issue.number] | index($issue) as \$mine | if \$mine == null then empty else .[:\$mine][] end") || {
    release_slot "which ticket took its slot first could not be read from GitHub"
    die "Issue #$issue was not started: another ticket asked for the last slot at the same moment, and which took it first could not be read from GitHub. Its slot was released; add the ready label again to start the build."
  }
  # With or without a draft: one left unfinished held no slot while its ticket waited with ready.
  while read -r number; do
    [ -z "$number" ] || in_progress_now=$(grep -vE "^$number #$number \(being built(, in [^)]*)?\)$" <<<"$in_progress_now" || true)
  done <<<"$later"
  taken=$(no_free_slot "$in_progress_now")
fi
if [ -n "$taken" ]; then
  gh issue edit "$issue" --remove-label in-progress --add-label ready ${unaccepted[@]+"${unaccepted[@]}"} >/dev/null \
    || die "Issue #$issue was not started (another ticket took the last slot at the same moment), and its labels could not be put back: it holds a slot with no build until in-progress is removed by hand."
  full "$taken" " Another ticket asked for the last slot at the same moment as this one, and took it." \
    || die "Issue #$issue waits, because another ticket took the last slot at the same moment, but it could not be notified. Its slot was released, and it is started when a slot frees."
  skip "another ticket took the last slot at the same moment as issue #$issue, which waits with ready until a slot frees"
fi

# Its agents run on the second model while the first's limit holds it; a run whose model cannot be read starts on the first.
"$script_dir/usage-limit.sh" start "$issue" "its build" >&2 || echo "Issue #$issue: its build runs on the first model." >&2
echo "start=true" >> "$outputs"
echo "started: issue #$issue takes a slot, with $(others "$in_progress_now") other tickets in progress"
