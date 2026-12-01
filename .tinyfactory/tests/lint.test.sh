#!/usr/bin/env bash
# Tests for lint.sh: every check runs, in turn, and the first that fails stops it with its status.
. "$(dirname "$0")/helpers.sh"

# The checks lint.sh names, in its order.
names() { sed -n -E 's|^\.tinyfactory/scripts/([a-z-]+\.sh).*|\1|p' "$scripts/lint.sh"; }
# checks <failing> <status>: stand-ins for those checks, each noting that it ran; <failing> exits <status>.
checks() {
  mkdir -p .tinyfactory/scripts
  cp "$scripts/lint.sh" .tinyfactory/scripts/lint.sh
  for name in $(names); do
    printf '#!/usr/bin/env bash\necho %s >> "%s/ran"\n' "$name" "$T" > ".tinyfactory/scripts/$name"
    [ "$name" != "$1" ] || echo "exit $2" >> ".tinyfactory/scripts/$name"
    chmod +x ".tinyfactory/scripts/$name"
  done
}

scenario "runs every check it names, in its order"
checks none 0
run .tinyfactory/scripts/lint.sh
expect_status 0
[ "$(paste -sd ' ' - < "$T/ran")" = "$(names | paste -sd ' ' -)" ] \
  || fail "expected $(names | paste -sd ' ' -), got: $(paste -sd ' ' - < "$T/ran")"

scenario "stops at the first check that fails, with its status"
second=$(names | sed -n 2p)
checks "$second" 3
run .tinyfactory/scripts/lint.sh
expect_status 3
[ "$(tail -n 1 "$T/ran")" = "$second" ] || fail "expected no check to run after $second, got: $(paste -sd ' ' - < "$T/ran")"

scenario "the root's lint runs it first"
case "$(jq -r .scripts.lint "$root/package.json")" in
  .tinyfactory/scripts/lint.sh | ".tinyfactory/scripts/lint.sh && "*) ;;
  *) fail "expected the lint script in $root/package.json to start with .tinyfactory/scripts/lint.sh, got $(jq -r .scripts.lint "$root/package.json")" ;;
esac
