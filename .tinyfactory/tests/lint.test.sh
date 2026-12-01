#!/usr/bin/env bash
# Tests for lint.sh: every check runs, in turn, and the first that fails stops it with its status.
. "$(dirname "$0")/helpers.sh"

# checks <failing> <status>: stand-ins for the checks lint.sh names, each noting that it ran; <failing> exits <status>.
checks() {
  mkdir -p .tinyfactory/scripts
  cp "$scripts/lint.sh" .tinyfactory/scripts/lint.sh
  for name in $(sed -n -E 's|^\.tinyfactory/scripts/([a-z-]+\.sh).*|\1|p' "$scripts/lint.sh"); do
    [ "$name" = lint.sh ] && continue
    printf '#!/usr/bin/env bash\necho %s >> "%s/ran"\n' "$name" "$T" > ".tinyfactory/scripts/$name"
    [ "$name" != "$1" ] || echo "exit $2" >> ".tinyfactory/scripts/$name"
    chmod +x ".tinyfactory/scripts/$name"
  done
}

scenario "runs every check the repo's lint ran, in that order"
checks none 0
run .tinyfactory/scripts/lint.sh
expect_status 0
[ "$(paste -sd ' ' - < "$T/ran")" = "check-inventory.sh check-decisions.sh check-free-tier.sh check-citations.sh check-rule-files.sh check-reference-feature.sh readme.sh check-action-pins.sh check-factory.sh" ] \
  || fail "expected the nine checks in order, got: $(paste -sd ' ' - < "$T/ran")"

scenario "stops at the first check that fails, with its status"
checks check-citations.sh 3
run .tinyfactory/scripts/lint.sh
expect_status 3
[ "$(tail -n 1 "$T/ran")" = check-citations.sh ] || fail "expected no check to run after check-citations.sh, got: $(paste -sd ' ' - < "$T/ran")"

scenario "this repo's lint runs it"
[ "$(jq -r .scripts.lint "$root/package.json")" = .tinyfactory/scripts/lint.sh ] \
  || fail "expected the lint script in $root/package.json to be .tinyfactory/scripts/lint.sh"
