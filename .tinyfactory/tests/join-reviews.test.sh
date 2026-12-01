#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/join-reviews.sh, which writes what one session reviewing for Adam and Ryan is given.
. "$(dirname "$0")/helpers.sh"

skills() { echo "Adam's skill." > adam.md; echo "Ryan's skill." > ryan.md; }
join() { ADAM_PROMPT="You are Adam." RYAN_PROMPT="You are Ryan." run "$scripts/join-reviews.sh" adam.md ryan.md out; }
export ADAM_SCHEMA='{"kinds":["design"]}' RYAN_SCHEMA='{"kinds":["bug"]}'

scenario "writes both skills, both formats under adam and ryan, and both prompts after the line that says whose answer goes where"
skills
join
expect_status 0
[ "$(cat out/skills.md)" = "Adam's skill."$'\n\n'"Ryan's skill." ] || fail "expected both skills, not: $(cat out/skills.md)"
[ "$(cat out/schema.json)" = '{"type":"object","properties":{"adam":{"kinds":["design"]},"ryan":{"kinds":["bug"]}},"required":["adam","ryan"],"additionalProperties":false}' ] \
  || fail "expected both formats under adam and ryan, not: $(cat out/schema.json)"
[ "$(cat out/prompt.md)" = "One session gives both reviews: Adam's findings go in adam, and Ryan's in ryan."$'\n\n'"You are Adam."$'\n\n'"You are Ryan." ] \
  || fail "expected both prompts, not: $(cat out/prompt.md)"

scenario "a skill it cannot read: exits 1, says which, and writes nothing"
echo "Adam's skill." > adam.md
join
expect_status 1
expect_output "join-reviews.sh: adam.md or ryan.md could not be read, so one session cannot be given both skills."
[ ! -e out ] || fail "expected nothing written"

scenario "a format that is not JSON: exits 1, says so, and writes nothing"
skills
ADAM_SCHEMA='{"kinds":' join
expect_status 1
expect_output "join-reviews.sh: ADAM_SCHEMA or RYAN_SCHEMA is not JSON, so one session cannot be given both formats."
[ ! -e out ] || fail "expected nothing written"

scenario "a directory it cannot make, as a file holds its name: exits 1 and says so"
skills
echo "a file" > out
join
expect_status 1
expect_output "join-reviews.sh: could not write to out."
[ "$(cat out)" = "a file" ] || fail "expected the file left as it was"

scenario "not three arguments: prints the usage"
run "$scripts/join-reviews.sh" adam.md ryan.md
expect_status 2
expect_output "Usage: join-reviews.sh <adam's skill> <ryan's skill> <directory>"
