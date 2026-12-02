#!/usr/bin/env bash
# Tests for bootstrap's console-app.sh: the console's app, installed here alone, and its variables on Vercel.
. "$(dirname "$0")/helpers.sh"

console_app="$root/.claude/skills/bootstrap/scripts/console-app.sh"
client_secret="client-secret-of-the-console"
cookie_secret="Y29va2llLXNlY3JldC1vZi10aGlydHktdHdvLWNoYXJz"

# a_project: production answers at https://myapp.example; Vercel lists the variables in $T/vercel as `KEY target` lines
# and adds each one posted to it, unless $T/vercel-forgets is there; $T/fail holds a word of the call to fail. The app
# GitHub makes is installed on owner/myapp alone, with the permissions in $T/granted. $T/manifest gets what was posted.
a_project() {
  echo "DATABASE_URL production" > "$T/vercel"
  echo none > "$T/fail"
  : > "$T/posted"
  echo '{"issues":"write","pull_requests":"write","contents":"read","actions":"read","actions_variables":"read","metadata":"read"}' > "$T/granted"
  stub gh '
    if grep -qF -- "$(cat "$T/fail")" <<<"gh $*"; then echo "gh: could not connect" >&2; exit 1; fi
    case "$*" in
      "api user "*) json "{\"login\":\"owner\"}" "$@" ;;
      "variable get PRODUCTION_URL -R owner/myapp") [ -f "$T/no-address" ] || echo "https://myapp.example" ;;
      "api -X POST app-manifests/code-1/conversions")
        echo "{\"slug\":\"myapp-console\",\"client_id\":\"Iv23console\",\"client_secret\":\"'"$client_secret"'\",\"pem\":\"key\"}" ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
  stub npx '
    if grep -qF -- "$(cat "$T/fail")" <<<"npx $*"; then echo "could not connect" >&2; exit 1; fi
    case "$*" in
      "--yes vercel@latest api /v9/projects/myapp/env --raw")
        jq -Rc "split(\" \") | {key: .[0], target: [.[1]]}" "$T/vercel" | jq -sc "{envs: .}" ;;
      "--yes vercel@latest api /v10/projects/myapp/env -X POST --input - --raw")
        body=$(cat); printf "%s\n" "$body" >> "$T/posted"
        if grep -qF -- "$(cat "$T/fail")" <<<"reject $(jq -r .key <<<"$body")"; then echo "rejected" >&2; exit 1; fi
        [ -f "$T/vercel-forgets" ] || jq -r "\"\(.key) \(.target[0])\"" <<<"$body" >> "$T/vercel"
        echo "$body" ;;
      *) echo "unexpected call: npx $*" >&2; exit 1 ;;
    esac'
  stub python3 'printf "%s" "$MANIFEST" > "$T/manifest"; echo code-1'
  stub openssl '
    case "$*" in
      "rand -base64 32") echo "'"$cookie_secret"'" ;;
      *) cat > /dev/null; echo signed ;;
    esac'
  stub open 'exit 0'
  stub perl 'exit 0'
  stub curl '
    case "$*" in
      *"/repos/owner/myapp/installation")
        jq -c "{id: 3, repository_selection: \"selected\", permissions: .}" "$T/granted" ;;
      *"/app/installations/3/access_tokens") echo "{\"token\":\"t\"}" ;;
      *"/installation/repositories?per_page=2") echo "{\"total_count\":1,\"repositories\":[{\"full_name\":\"owner/myapp\"}]}" ;;
      *"/installation/token") ;;
      *) echo "unexpected call: curl $*" >&2; exit 1 ;;
    esac'
}
all_set() { printf '%s\n' "CONSOLE_GITHUB_CLIENT_ID production" "CONSOLE_GITHUB_CLIENT_SECRET production" "CONSOLE_COOKIE_SECRET production" >> "$T/vercel"; }
posted() { jq -e "$1" "$T/posted" >/dev/null 2>&1 || fail "expected Vercel to be sent a variable matching: $1"; }

scenario "makes the console's app, installed here alone, and sets its client ID, client secret and a cookie key for production"
a_project
run "$console_app" myapp
expect_status 0
jq -e '.callback_urls == ["https://myapp.example/factory/callback"]' "$T/manifest" >/dev/null \
  || fail "expected sign-in to return to /factory/callback on production, got: $(cat "$T/manifest")"
jq -e '.default_permissions == {issues: "write", pull_requests: "write", contents: "read", actions: "read", actions_variables: "read"}' "$T/manifest" >/dev/null \
  || fail "expected the app to ask for exactly the console's permissions, got: $(cat "$T/manifest")"
posted 'select(.key == "CONSOLE_GITHUB_CLIENT_ID" and .value == "Iv23console" and .target == ["production"])'
posted 'select(.key == "CONSOLE_GITHUB_CLIENT_SECRET" and .value == "'"$client_secret"'" and .type == "sensitive" and .target == ["production"])'
posted 'select(.key == "CONSOLE_COOKIE_SECRET" and .value == "'"$cookie_secret"'" and .type == "sensitive" and .target == ["production"])'
expect_output "console app ok"
expect_no_output "AN APP IS LEFT ON GITHUB"

scenario "never prints the client secret or the cookie key, nor passes either as an argument"
a_project
# jq records its arguments too, then runs the real one.
stub jq "exec '$(type -P jq)' \"\$@\""
run "$console_app" myapp
expect_status 0
expect_no_output "$client_secret"
expect_no_output "$cookie_secret"
expect_no_call "$client_secret"
expect_no_call "$cookie_secret"

scenario "rerun, changes nothing: no app is made and no variable is sent"
a_project
all_set
run "$console_app" myapp
expect_status 0
expect_no_call "python3"
expect_no_call "/v10/projects"
expect_output "console app ok"

scenario "with the app made, sets only the cookie key Vercel does not list"
a_project
printf '%s\n' "CONSOLE_GITHUB_CLIENT_ID production" "CONSOLE_GITHUB_CLIENT_SECRET production" >> "$T/vercel"
run "$console_app" myapp
expect_status 0
expect_no_call "python3"
[ "$(jq -sc 'map(.key)' "$T/posted")" = '["CONSOLE_COOKIE_SECRET"]' ] || fail "expected only the cookie key sent, got: $(cat "$T/posted")"

scenario "a variable set for previews alone is not production's: the app is made"
a_project
printf '%s\n' "CONSOLE_GITHUB_CLIENT_ID preview" "CONSOLE_GITHUB_CLIENT_SECRET preview" "CONSOLE_COOKIE_SECRET preview" >> "$T/vercel"
run "$console_app" myapp
expect_status 0
expect_call "python3"
posted 'select(.key == "CONSOLE_COOKIE_SECRET" and .target == ["production"])'

scenario "stops, making no app, when Vercel lists only one of the app's two variables, left by a run that stopped"
a_project
echo "CONSOLE_GITHUB_CLIENT_SECRET production" >> "$T/vercel"
run "$console_app" myapp
expect_failure
expect_output "Vercel lists only one of CONSOLE_GITHUB_CLIENT_ID and CONSOLE_GITHUB_CLIENT_SECRET"
expect_output "https://github.com/settings/apps"
expect_no_call "python3"
expect_no_call "/v10/projects"

scenario "rejects an app installed with other permissions than it asks for, and stores nothing of it"
a_project
echo '{"issues":"write","pull_requests":"write","contents":"write","actions":"read","actions_variables":"read","metadata":"read"}' > "$T/granted"
run "$console_app" myapp
expect_failure
expect_output "installed with the permissions"
expect_output "AN APP IS LEFT ON GITHUB and its credentials are stored nowhere: 'myapp-console'"
expect_no_call "/v10/projects"

scenario "rejects an app installed with fewer permissions than it asks for"
a_project
echo '{"issues":"write","pull_requests":"write","contents":"read","actions":"read","metadata":"read"}' > "$T/granted"
run "$console_app" myapp
expect_failure
expect_output "installed with the permissions"
expect_no_call "/v10/projects"

for call in "npx --yes vercel@latest api /v9/projects/myapp/env" "gh api user" "gh variable get PRODUCTION_URL"; do
  scenario "stops before an app is made when it cannot read what it needs: $call"
  a_project
  echo "$call" > "$T/fail"
  run "$console_app" myapp
  expect_failure
  expect_output "cannot "
  expect_no_call "python3"
  expect_no_output "console app ok"
done

scenario "stops before an app is made while production has no address"
a_project
touch "$T/no-address"
run "$console_app" myapp
expect_failure
expect_output "PRODUCTION_URL of owner/myapp is empty"
expect_no_call "python3"

scenario "says the app is left on GitHub when GitHub cannot turn the code into an app"
a_project
echo "gh api -X POST app-manifests" > "$T/fail"
run "$console_app" myapp
expect_failure
expect_output "AN APP IS LEFT ON GITHUB"
expect_no_call "/v10/projects"

for key in CONSOLE_GITHUB_CLIENT_SECRET CONSOLE_GITHUB_CLIENT_ID; do
  scenario "says the app is left on GitHub when Vercel rejects $key"
  a_project
  echo "reject $key" > "$T/fail"
  run "$console_app" myapp
  expect_failure
  expect_output "Vercel rejected $key"
  expect_output "AN APP IS LEFT ON GITHUB"
  expect_no_output "console app ok"
done

scenario "stops when Vercel rejects the cookie key, with the app's variables kept"
a_project
echo "reject CONSOLE_COOKIE_SECRET" > "$T/fail"
run "$console_app" myapp
expect_failure
expect_output "CONSOLE_COOKIE_SECRET"
expect_no_output "AN APP IS LEFT ON GITHUB"
expect_no_output "console app ok"

scenario "does not take Vercel's word: stops when a variable it was sent is not listed afterwards"
a_project
touch "$T/vercel-forgets"
run "$console_app" myapp
expect_failure
expect_output "Vercel does not list CONSOLE_GITHUB_CLIENT_ID for production after it was set"
expect_no_output "console app ok"
