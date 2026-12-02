#!/usr/bin/env bash
# Tests for bootstrap's database.sh: Neon's terms are shown and agreed to at a terminal before Vercel accepts them.
. "$(dirname "$0")/helpers.sh"

database="$root/.claude/skills/bootstrap/scripts/database.sh"

# vercel_holds: the login is in two teams, and Vercel has the project shop in the team team_2, with previews kept one
# day unless $T/keep holds another number of days, and the links to Neon's terms. It has the database once $T/created
# is there, connected with $T/deployments, which starts with a branch per preview and changes with each PATCH Vercel
# takes; $T/fail holds a word of the call to fail.
on='{"required":true,"actions":[{"slug":"Neon","environments":["preview"]}]}'
vercel_holds() {
  echo none > "$T/fail"
  echo "$on" > "$T/deployments"
  echo 1 > "$T/keep"
  stub npx '
    if grep -qF -- "$(cat "$T/fail")" <<<"$*"; then echo "Error: could not reach Vercel" >&2; exit 1; fi
    shift 2
    case "$*" in
      "link "*)
        [ ! -t 0 ] || echo "vercel link read the terminal" >> "$T/calls"
        [ "$*" = "link --yes --project shop --scope team_2" ] \
          || { echo "Error: Multiple teams found. Re-run this command with \"--scope <slug>\"." >&2; exit 1; } ;;
      "integration resource inspect shop --json")
        [ -e "$T/created" ] || exit 1
        echo "{\"resource\":{\"id\":\"store_1\",\"dashboard\":\"https://vercel.com/team/shop\"}}" ;;
      "api /v2/integrations/integration/neon --raw")
        echo "{\"eulaDocUri\":\"https://neon.example/terms\",\"privacyDocUri\":\"https://neon.example/privacy\"}" ;;
      "integration accept-terms neon --yes") ;;
      "integration add neon "*) touch "$T/created" ;;
      "api /v9/projects/shop/env --raw") echo "{\"envs\":[{\"key\":\"DATABASE_URL\"}]}" ;;
      "api /v1/storage/stores/store_1 --raw")
        jq -c "{store: {projectsMetadata: [{id: \"connection_1\", name: \"shop\", deployments: .}]}}" "$T/deployments" ;;
      "api /v1/storage/stores/store_1/connections/connection_1 -X PATCH --input - --raw") jq -c .deployments > "$T/deployments" ;;
      "api /v9/projects/shop --raw") echo "{\"accountId\":\"team_2\",\"deploymentExpiration\":{\"expirationDays\":$(cat "$T/keep"),\"expirationDaysCanceled\":1,\"expirationDaysErrored\":1}}" ;;
      *) echo "unexpected call: vercel $*" >&2; exit 1 ;;
    esac'
}
expect_the_links() {
  expect_output "Vercel marketplace addendum: https://vercel.com/legal/integration-marketplace-end-users-addendum"
  expect_output "Neon terms of service: https://neon.example/terms"
  expect_output "Neon privacy policy: https://neon.example/privacy"
}
expect_nothing_accepted() {
  expect_no_call "accept-terms"
  expect_no_call "integration add"
}

scenario "shows the links, and creates the database once the person at the terminal agrees"
vercel_holds
run at_terminal y "$database" shop
expect_status 0
expect_the_links
expect_calls 1 "integration accept-terms neon --yes"
expect_calls 1 "integration add neon --name shop"
expect_output "created database 'shop'"

scenario "waits after opening the retention page for a database it made, and ends done once previews are kept a day"
vercel_holds
echo 30 > "$T/keep"
stub open 'echo 1 > "$T/keep"'
run at_terminal $'y\n' "$database" shop
expect_status 0
expect_call "open https://vercel.com/team/shop/settings/build-and-deployment#deployment-retention-policy"
expect_output "Press Enter once you have saved it"
expect_output "database ok: 'shop' is connected, and previews are kept for one day"
expect_no_output "left for you"

scenario "leaves the owner the clicks for the retention when it is still longer than a day after they press Enter"
vercel_holds
echo 30 > "$T/keep"
stub open 'exit 0'
run at_terminal $'y\n' "$database" shop
expect_status 0
expect_output "$(printf 'database: Vercel'"'"'s API rejects the retention of previews, so set it to one day at https://vercel.com/team/shop/settings/build-and-deployment#deployment-retention-policy (now: up to 30 days)\n   find     Deployment Retention Policy')"
expect_no_output "database ok"

scenario "links to the team that holds the project, without reading the terminal, where the login is in two teams"
vercel_holds
run at_terminal y "$database" shop
expect_status 0
expect_calls 1 "link --yes --project shop --scope team_2"
expect_no_call "vercel link read the terminal"

scenario "stops with Vercel's message when the link fails, and creates no database"
vercel_holds
echo "link " > "$T/fail"
run at_terminal y "$database" shop
expect_status 1
expect_output "could not reach Vercel"
expect_output "could not link this directory to the Vercel project 'shop'"
expect_no_call "integration"

scenario "stops, linking nothing, when the project's team cannot be read"
vercel_holds
echo "/v9/projects/shop --raw" > "$T/fail"
run "$database" shop </dev/null
expect_status 1
expect_output "could not read which Vercel team holds the project 'shop'"
expect_no_call "link"

scenario "shows the links, and accepts nothing for a person who answers no"
vercel_holds
run at_terminal no "$database" shop
expect_status 1
expect_the_links
expect_nothing_accepted
expect_output "database not created: the terms were not agreed to"

scenario "accepts nothing for a person who only presses Enter"
vercel_holds
run at_terminal "" "$database" shop
expect_status 1
expect_nothing_accepted

scenario "shows the links and stops, saying why, where nobody is at a terminal"
vercel_holds
run "$database" shop </dev/null
expect_status 1
expect_the_links
expect_nothing_accepted
expect_output "database not created: nobody is at a terminal to agree to these terms"
expect_output "   cd $PWD && $database shop"

scenario "asks nothing where the database already exists, so a run with no terminal confirms it"
vercel_holds
touch "$T/created"
run "$database" shop </dev/null
expect_status 0
expect_no_output "accepts these terms"
expect_nothing_accepted
expect_output "database ok"

scenario "stops, accepting nothing, when Vercel does not answer with the links"
vercel_holds
echo "integrations/integration/neon" > "$T/fail"
run at_terminal y "$database" shop
expect_status 1
expect_nothing_accepted
expect_output "could not read the links to Neon's terms from Vercel"

scenario "stops, accepting nothing, when Vercel answers with no link"
vercel_holds
replace_first "$(cat "$T/bin/npx")" '{\"eulaDocUri\":\"https://neon.example/terms\",\"privacyDocUri\":\"https://neon.example/privacy\"}' '{\"error\":{\"code\":\"forbidden\"}}'
printf '%s\n' "$replaced" > "$T/bin/npx"
run at_terminal y "$database" shop
expect_status 1
expect_nothing_accepted
expect_output "could not read the links to Neon's terms from Vercel"

scenario "creates no database when Vercel fails to accept the terms"
vercel_holds
echo "accept-terms" > "$T/fail"
run at_terminal y "$database" shop
expect_status 1
expect_no_call "integration add"
expect_output "Vercel did not accept Neon's terms, so no database was created"

# The two settings without which a preview builds on production's database (#718).
required="Require Active Resource Before Deploy"
branch="Create Database Branch For Deployment: Preview"
patch="api /v1/storage/stores/store_1/connections/connection_1 -X PATCH"

scenario "changes nothing on a connection with both settings on"
vercel_holds
touch "$T/created"
run "$database" shop </dev/null
expect_status 0
expect_no_call "$patch"
expect_output "previews already get their own database branch"

for setting in required branch both; do
  case "$setting" in
    required) off='{"required":false,"actions":[{"slug":"Neon","environments":["preview"]}]}' ;;
    branch) off='{"required":true,"actions":[]}' ;;
    both) off='{}' ;;
  esac

  scenario "switches on a connection with $setting off"
  vercel_holds
  touch "$T/created"
  echo "$off" > "$T/deployments"
  run "$database" shop </dev/null
  expect_status 0
  expect_calls 1 "$patch"
  expect_output "previews now get their own database branch"

  scenario "fails, naming each setting still off, when Vercel keeps $setting off"
  vercel_holds
  touch "$T/created"
  echo "$off" > "$T/deployments"
  echo "-X PATCH" > "$T/fail"
  run "$database" shop </dev/null
  expect_status 1
  expect_output "previews would build on production's database"
  case "$setting" in
    required) expect_output "  - $required"; expect_no_output "$branch" ;;
    branch) expect_output "  - $branch"; expect_no_output "$required" ;;
    both) expect_output "  - $required"; expect_output "  - $branch" ;;
  esac
  expect_no_output "database ok"
done

scenario "stops, saying so, when the connection cannot be read"
vercel_holds
touch "$T/created"
echo "/v1/storage/stores/store_1 " > "$T/fail"
run "$database" shop </dev/null
expect_status 1
expect_output "could not read the database's connection to the Vercel project 'shop'"
expect_no_call "$patch"
expect_no_output "database ok"
