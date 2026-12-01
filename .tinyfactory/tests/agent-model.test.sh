#!/usr/bin/env bash
# Tests that every agent a workflow runs takes its model and effort as the owner's variables say.
. "$(dirname "$0")/helpers.sh"

# shellcheck disable=SC2016
model='--model ${{ env.MODEL || env.AGENT_MODEL }}'
# shellcheck disable=SC2016
plain='--model ${{ vars.AGENT_MODEL || '\''claude-fable-5-2'\'' }}'
# An effort given through the owner's variables, a role's own first, and medium with none.
# shellcheck disable=SC2016
effort='--effort \$\{\{ (vars\.AGENT_EFFORT(_[A-Z]+)? \|\| )+'\''medium'\'' \}\}'
# shellcheck disable=SC2016
first='  AGENT_MODEL: ${{ vars.AGENT_MODEL || '\''claude-fable-5-2'\'' }}'
# shellcheck disable=SC2016
second='  AGENT_MODEL_FALLBACK: ${{ vars.AGENT_MODEL_FALLBACK || '\''claude-opus-5-5'\'' }}'

lines() { grep -n -v '^[[:space:]]*#' "$root"/.tinyfactory/workflows/*.yml | sed "s|^$root/||"; }
agents() { grep -c -E 'uses: anthropics/claude-code-action@|^[[:space:]]*(claude -p|\.tinyfactory/scripts/review\.sh sessions) ' "$1" || true; }
# A job's first step, which writes MODEL: each script that decides whether an agent's run starts calls usage-limit.sh.
gated() { grep -q -E 'usage-limit\.sh (wait|start)|start-build\.sh|begin-fix-round\.sh|start-refine\.sh' "$1"; }
# model_for <file>: the model a workflow's agents are given; one with no such first step reads the variable itself.
model_for() { if gated "$1"; then echo "$model"; else echo "$plain"; fi; }

scenario "no workflow names a model or an effort except through the owner's variables"
rest=$(lines | sed -E "s/$effort//g" | awk -v model="$model" -v plain="$plain" -v first="$first" -v second="$second" '{
  while ((at = index($0, model))) $0 = substr($0, 1, at - 1) substr($0, at + length(model))
  while ((at = index($0, plain))) $0 = substr($0, 1, at - 1) substr($0, at + length(plain))
  line = $0; sub(/^[^:]*:[0-9]+:/, "", line)
  if (line == first || line == second) next
  print
}')
found=$(grep -E -e '--(model|effort)([ =]|$)|claude-[a-z]+-[0-9]|AGENT_(MODEL|EFFORT)|env\.MODEL' <<<"$rest" || true)
[ -z "$found" ] || fail "expected a model only as \`$model\` or \`$plain\`, an effort only through the AGENT_EFFORT variables, and AGENT_MODEL only in the workflow's env, got:
$found"

scenario "every agent a workflow runs is given the model and the effort, and a workflow that writes MODEL names the first model"
for file in "$root"/.tinyfactory/workflows/*.yml; do
  count=$(agents "$file")
  given=$(grep -c -E -- "$(sed 's/[][$|{}().*+?^\\]/\\&/g' <<<"$(model_for "$file")") $effort" "$file" || true)
  [ "$count" = "$given" ] || fail "expected each of the $count agents of ${file##*/} to be given \`$(model_for "$file")\` and an effort, and $given are"
  [ "$count" = 0 ] || ! gated "$file" || grep -qxF -- "$first" "$file" || fail "expected ${file##*/}, which runs an agent, to define AGENT_MODEL in its env"
done
[ "$(lines | grep -c -F -- "$model --effort")" -gt 0 ] && [ "$(lines | grep -c -F -- "$plain --effort")" -gt 0 ] || fail "expected the workflows to run at least one agent"

scenario "a review and a retro take their own effort when the owner set it, and every agent takes AGENT_EFFORT otherwise"
# Each context: the owner's variables, then the effort a review, a retro and any other agent then runs at.
contexts=(
  '{"vars":{}} medium medium medium'
  '{"vars":{"AGENT_EFFORT":"xhigh"}} xhigh xhigh xhigh'
  '{"vars":{"AGENT_EFFORT_REVIEW":"low","AGENT_EFFORT_RETRO":"high"}} low high medium'
  '{"vars":{"AGENT_EFFORT":"xhigh","AGENT_EFFORT_REVIEW":"low","AGENT_EFFORT_RETRO":"high"}} low high xhigh'
)
for file in "$root"/.tinyfactory/workflows/*.yml; do
  # ci.yml runs Adam and Ryan, and retro.yml only retros.
  case "${file##*/}" in ci.yml) role=review ;; retro.yml) role=retro ;; *) role=other ;; esac
  [ "$role" = other ] || [ "$(agents "$file")" -gt 0 ] || fail "expected ${file##*/} to run a $role"
  while IFS= read -r given; do
    for context in "${contexts[@]}"; do
      read -r vars review retro other <<<"$context"
      want=${!role}
      got=$(sed 's/^--effort \${{ \(.*\) }}$/\1/' <<<"$given" | expression "$vars")
      [ "$got" = "$want" ] || fail "expected a $role in ${file##*/}, given \`$given\`, to run at $want with $vars, and it runs at $got"
    done
  done < <(grep -v '^[[:space:]]*#' "$file" | grep -o -E -- "$effort")
done

scenario "a workflow whose first step decides whether its agents start names the second model, and only such a one"
for file in "$root"/.tinyfactory/workflows/*.yml; do
  if [ "$(agents "$file")" != 0 ] && gated "$file"; then
    grep -qxF -- "$second" "$file" || fail "expected ${file##*/} to define AGENT_MODEL_FALLBACK in its env"
  else
    ! grep -qF -- "$second" "$file" || fail "expected ${file##*/}, which chooses no model, not to define AGENT_MODEL_FALLBACK"
  fi
done
