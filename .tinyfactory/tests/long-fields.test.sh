#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/long-fields.sh, which names a verdict's fields over 40 words, and for ci.yml's schemas.
. "$(dirname "$0")/helpers.sh"

words() { local n; for ((n = 1; n < $1; n++)); do printf 'word '; done; printf 'end.'; }
expect_said() { [ "$out" = "$1" ] || fail "expected it to print: $1"; }

scenario "a verdict whose fields are all 40 words or fewer has none"
OUTPUT="{\"verdict\":\"fail\",\"findings\":[{\"file\":\"a.ts\",\"line\":4,\"problem\":\"$(words 40)\",\"fix\":\"$(words 40)\"}],\"assumptions\":[{\"assumes\":\"$(words 40)\",\"if_wrong\":\"$(words 40)\"}]}" \
  run "$scripts/long-fields.sh"
expect_status 0
expect_said ""

scenario "a finding's field of 41 words is named, with its finding's number and its length"
OUTPUT="{\"verdict\":\"fail\",\"findings\":[{\"file\":\"a.ts\",\"problem\":\"Wrong.\",\"fix\":\"Right it.\"},{\"file\":\"b.ts\",\"problem\":\"$(words 41)\",\"fix\":\"Right it.\"}],\"assumptions\":[]}" \
  run "$scripts/long-fields.sh"
expect_status 0
expect_said 'finding 2'"'"'s `problem` is 41 words'

scenario "every long field is named on one line: a finding's fix and each part of an assumption"
OUTPUT="{\"verdict\":\"pass\",\"findings\":[{\"file\":\"a.ts\",\"problem\":\"Wrong.\",\"fix\":\"$(words 57)\"}],\"assumptions\":[{\"assumes\":\"$(words 41)\",\"if_wrong\":\"$(words 43)\"}]}" \
  run "$scripts/long-fields.sh"
expect_status 0
expect_said 'finding 1'"'"'s `fix` is 57 words; assumption 1'"'"'s `assumes` is 41 words; assumption 1'"'"'s `if_wrong` is 43 words'

scenario "words are counted across lines and runs of spaces, not by them"
OUTPUT=$(jq -n --arg text "$(printf 'word  \n\n   %.0s' $(seq 40))" '{verdict: "fail", findings: [{file: "a.ts", problem: $text, fix: "Right it."}]}') \
  run "$scripts/long-fields.sh"
expect_status 0
expect_said ""

scenario "a key the schema does not name is never named, whatever it holds: its name is the reviewer's own text"
OUTPUT=$(jq -n --arg text "$(words 41)" '{verdict: "fail", findings: [{file: "a.ts", problem: "Wrong.", fix: "Right it.", "x`\nsession=stolen\n@claude": $text, note: $text}], assumptions: [{assumes: "It holds.", if_wrong: "It breaks.", "y\ncontinue=false": $text}]}') \
  run "$scripts/long-fields.sh"
expect_status 0
expect_said ""

scenario "a long field beside such a key is still named, on one line"
OUTPUT=$(jq -n --arg text "$(words 41)" '{verdict: "fail", findings: [{file: "a.ts", problem: "Wrong.", fix: $text, "x\nsession=stolen": $text}], assumptions: []}') \
  run "$scripts/long-fields.sh"
expect_status 0
expect_said 'finding 1'"'"'s `fix` is 41 words'

scenario "a result that is not a verdict, or no result at all, has no long field and is no error"
for result in "" "not json" '"a string"' '[1,2]' '{"verdict":"pass"}' '{"findings":"none","assumptions":[3,null]}' '{"findings":[],"assumptions":"four of them"}'; do
  OUTPUT="$result" run "$scripts/long-fields.sh"
  expect_status 0
  expect_said ""
done
env -u OUTPUT "$scripts/long-fields.sh" > "$T/out" 2>&1 || fail "expected no error with OUTPUT unset"
[ ! -s "$T/out" ] || fail "expected nothing printed with OUTPUT unset"

# schema <NAME>: that reviewer's schema, as the review job in ci.yml gives it.
schema() { sed -n "s/^          $1_SCHEMA: '\(.*\)'\$/\1/p" "$root/.tinyfactory/workflows/ci.yml"; }
# refused <NAME> <verdict>: prints each `maxItems` and `maxLength` of that reviewer's schema the verdict breaks, and where.
# jq counts a string's characters as JSON Schema does, by code point.
refused() {
  jq -r --argjson schema "$(schema "$1")" '
    def broken($s; $at): (if type == "array" and $s.maxItems and length > $s.maxItems then "maxItems \($at | join("/"))" else empty end),
      (if type == "string" and $s.maxLength and length > $s.maxLength then "maxLength \($at | join("/"))" else empty end),
      (if type == "object" then . as $o | $s.properties // {} | to_entries[] | .key as $k | select($o | has($k)) | .value as $sub
        | $o[$k] | broken($sub; $at + [$k]) else empty end),
      (if type == "array" and $s.items then to_entries[] | .key as $i | .value | broken($s.items; $at + [$i | tostring]) else empty end);
    broken($schema; [])' <<<"$2"
}
# verdict <assumptions> <text>: a verdict whose finding's problem and each if_wrong is the text.
verdict() { jq -nc --arg text "$2" --argjson n "$1" '{findings: [{file: "a.ts", kind: "bug", problem: $text, fix: "Right it."}], assumptions: [range($n) | {assumes: "It holds.", if_wrong: $text}]}'; }
# The longest field of 40 words or fewer in past verdicts held 294 characters.
long_words() { printf '%s ' $(seq -f 'abcdefg%g' 35) | head -c 286; printf 'end.end.'; }

scenario "both reviewers' schemas hold at most 3 assumptions and 300 characters in each field long-fields.sh counts"
for name in ADAM RYAN; do
  [ "$(schema "$name" | jq -c '.properties | [.assumptions.maxItems, (.findings.items.properties | .file, .problem, .fix | .maxLength),
    (.assumptions.items.properties | .assumes, .if_wrong | .maxLength)]')" = '[3,300,300,300,300,300]' ] || fail "expected ${name}_SCHEMA to hold the limits, got: $(schema "$name")"
done

scenario "a verdict within the limits is taken by both schemas: three assumptions, and a field of 40 words in 294 characters"
text=$(long_words)
[ "${#text}" = 294 ] && [ "$(wc -w <<<"$text" | tr -d ' ')" -le 40 ] || fail "expected a field of 40 words or fewer in 294 characters, got: $text"
for name in ADAM RYAN; do
  why=$(refused "$name" "$(verdict 3 "$text")") || fail "expected ${name}_SCHEMA to be read: $why"
  [ -z "$why" ] || fail "expected ${name}_SCHEMA to take the verdict, got: $why"
done

scenario "a verdict over the limits is refused by both schemas before long-fields.sh reads it: a fourth assumption, or a field of 301 characters"
for name in ADAM RYAN; do
  why=$(refused "$name" "$(verdict 4 "It breaks.")") || fail "expected ${name}_SCHEMA to be read: $why"
  [ "$why" = "maxItems assumptions" ] || fail "expected ${name}_SCHEMA to refuse a fourth assumption, got: $why"
  for field in findings/0/file findings/0/problem findings/0/fix assumptions/0/assumes assumptions/0/if_wrong; do
    why=$(refused "$name" "$(verdict 1 "It breaks." | jq -c --arg text "$(long_words)x.....z" --arg field "$field" 'setpath($field | split("/") | map(tonumber? // .); $text)')") \
      || fail "expected ${name}_SCHEMA to be read: $why"
    [ "$why" = "maxLength $field" ] || fail "expected ${name}_SCHEMA to refuse a \`$field\` of 301 characters, got: $why"
  done
done
