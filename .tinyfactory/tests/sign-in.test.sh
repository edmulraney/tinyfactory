#!/usr/bin/env bash
# Tests for bootstrap's sign-in.sh: the account module copied, Neon Auth on by emailed link alone, variables in Vercel.
. "$(dirname "$0")/helpers.sh"

sign_in="$root/.claude/skills/bootstrap/scripts/sign-in.sh"
seed="$root/.claude/skills/bootstrap/templates/accounts"
module=apps/web/src/domain/account
page=apps/web/src/app/sign-in
secret="c2VjcmV0LW9mLXRoaXJ0eS10d28tY2hhcmFjdGVycw=="

# a_product: has accounts; Vercel lists the variables in $T/vercel as `KEY target` lines; $T/fail holds a word of the call to fail.
# Neon holds each branch's two settings as `<Magic Link on> <email and password on>` in $T/settings-<branch id>, and a
# branch with no such file has Neon's own: no link, a password. $T/branches, when there, is the list of branches Neon
# answers, and $T/no-auth holds the id of each branch that has no Neon Auth, one a line. $T/domains holds the addresses
# production's branch trusts, one a line. The app is a scaffolded one's package.json, lockfile and workspace, and pnpm
# adds a package to the first two. As pnpm 11 and later do, pnpm stops the install while the workspace's allowBuilds map
# does not rule on core-js's build.
a_product() {
  echo "# Purpose" > PURPOSE.md
  mkdir -p apps/web
  echo '{"dependencies":{}}' > apps/web/package.json
  : > pnpm-lock.yaml
  printf 'packages:\n  - apps/*\n\nallowBuilds:\n  esbuild: true\n' > pnpm-workspace.yaml
  stub pnpm '
    if grep -qF -- "$(cat "$T/fail")" <<<"pnpm $*"; then echo "pnpm: could not connect" >&2; exit 1; fi
    [ "$*" = "--filter web add @neondatabase/auth@0.7.0-beta" ] || { echo "unexpected call: pnpm $*" >&2; exit 1; }
    awk "/^allowBuilds:\$/ { map = 1; next } /^[^ ]/ { map = 0 } map && /^  core-js: (true|false)\$/" pnpm-workspace.yaml | grep -q . \
      || { echo "ERR_PNPM_IGNORED_BUILDS: Ignored build scripts: core-js@3.51.0" >&2; exit 1; }
    jq ".dependencies[\"@neondatabase/auth\"] = \"0.7.0-beta\"" apps/web/package.json > "$T/package.json"
    mv "$T/package.json" apps/web/package.json
    echo "@neondatabase/auth@0.7.0-beta" >> pnpm-lock.yaml'
  echo "DATABASE_URL production" > "$T/vercel"
  echo "DATABASE_URL preview" >> "$T/vercel"
  echo none > "$T/fail"
  : > "$T/posted"
  : > "$T/no-auth"
  : > "$T/domains"
  touch "$T/signed-in"
  stub openssl '
    if grep -qF -- "$(cat "$T/fail")" <<<"openssl $*"; then exit 1; fi
    [ "$*" = "rand -base64 32" ] || { echo "unexpected call: openssl $*" >&2; exit 1; }
    echo "'"$secret"'"'
  stub gh '
    if grep -qF -- "$(cat "$T/fail")" <<<"gh $*"; then echo "gh: could not connect" >&2; exit 1; fi
    case "$*" in
      "api user "*) json "{\"login\":\"owner\"}" "$@" ;;
      "api repos/owner/myapp/actions/variables/NEON_PROJECT_ID "*) json "{\"value\":\"quiet-wood-1\"}" "$@" ;;
      "api repos/owner/myapp/actions/variables/PRODUCTION_URL "*) json "{\"value\":\"$([ -f "$T/no-address" ] || echo https://myapp.example)\"}" "$@" ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
  stub npx '
    if grep -qF -- "$(cat "$T/fail")" <<<"$*"; then echo "could not connect" >&2; exit 1; fi
    # Asked of every call about the sign-in of a branch, before the call is answered. A case of its own, because
    # the bash a Mac ships has no `;;&` to carry on to the next pattern.
    case "$*" in "--yes neonctl@latest api /projects/quiet-wood-1/branches/"*"/auth/"*)
      id=${4#/projects/quiet-wood-1/branches/}; id=${id%%/*}
      if grep -qxF -- "$id" "$T/no-auth"; then echo "ERROR: Neon Auth is not enabled for this branch" >&2; exit 1; fi ;;
    esac
    case "$*" in
      "--yes vercel@latest api /v9/projects/myapp/env --raw")
        if [ -f "$T/second-read-fails" ] && grep -q "neon-auth enable" "$T/calls"; then echo "could not connect" >&2; exit 1; fi
        jq -Rc "split(\" \") | {key: .[0], target: [.[1]]}" "$T/vercel" | jq -sc "{envs: .}" ;;
      "--yes vercel@latest api /v10/projects/myapp/env -X POST --input - --raw")
        body=$(cat); printf "%s\n" "$body" >> "$T/posted"
        if grep -qxF -- "$(jq -r "\"\(.key) \(.target[0])\"" <<<"$body")" "$T/vercel"; then echo "already exists" >&2; exit 1; fi
        [ -f "$T/vercel-forgets" ] || jq -r "\"\(.key) \(.target[0])\"" <<<"$body" >> "$T/vercel"
        echo "$body" ;;
      "--yes neonctl@latest neon-auth status --project-id quiet-wood-1 --branch "*" --output json")
        if grep -qxF -- "$8" "$T/no-auth"; then printf "\nNeon Auth is not configured for this branch\n\n"; exit 0; fi
        echo "{\"auth_provider\":\"better_auth\",\"branch_id\":\"$8\",\"base_url\":\"https://ep-$8.neonauth.aws.neon.tech/neondb/auth\"}" ;;
      "--yes neonctl@latest api /projects/quiet-wood-1/branches/"*"/auth/plugins")
        if [ -f "$T/read-back-fails" ] && grep -q "PATCH" "$T/calls"; then echo "could not connect" >&2; exit 1; fi
        id=${4#/projects/quiet-wood-1/branches/}; id=${id%/auth/plugins}
        read -r link password < <(cat "$T/settings-$id" 2>/dev/null || echo "false true")
        echo "{\"magic_link\":{\"enabled\":$link,\"expires_in\":5},\"email_and_password\":{\"enabled\":$password},\"allow_localhost\":true}" ;;
      "--yes neonctl@latest api /projects/quiet-wood-1/branches/"*"/auth/plugins/magic-link -X PATCH -F enabled=true")
        id=${4#/projects/quiet-wood-1/branches/}; id=${id%/auth/plugins/magic-link}
        read -r link password < <(cat "$T/settings-$id" 2>/dev/null || echo "false true")
        [ -f "$T/neon-keeps-settings" ] || echo "true $password" > "$T/settings-$id"
        echo "{\"enabled\":true,\"expires_in\":5,\"disable_sign_up\":false}" ;;
      "--yes neonctl@latest api /projects/quiet-wood-1/branches/"*"/auth/email_and_password -X PATCH -F enabled=false")
        id=${4#/projects/quiet-wood-1/branches/}; id=${id%/auth/email_and_password}
        read -r link password < <(cat "$T/settings-$id" 2>/dev/null || echo "false true")
        [ -f "$T/neon-keeps-settings" ] || echo "$link false" > "$T/settings-$id"
        echo "{\"enabled\":false,\"email_verification_method\":\"otp\"}" ;;
      "--yes neonctl@latest api /projects/quiet-wood-1/branches/br-main-1/auth/domains")
        if [ -f "$T/domains-read-back-fails" ] && grep -q "auth/domains -X POST" "$T/calls"; then echo "could not connect" >&2; exit 1; fi
        jq -Rc "{domain: ., auth_provider: \"better_auth\"}" "$T/domains" | jq -sc "{domains: .}" ;;
      "--yes neonctl@latest api /projects/quiet-wood-1/branches/br-main-1/auth/domains -X POST -f domain="*" -f auth_provider=better_auth")
        domain=${8#domain=}
        [ -f "$T/neon-forgets-domain" ] || echo "$domain" >> "$T/domains" ;;
      "--yes neonctl@latest me") [ -f "$T/signed-in" ] ;;
      "--yes neonctl@latest auth") touch "$T/signed-in" ;;
      "--yes neonctl@latest branches list --project-id quiet-wood-1 --output json")
        [ -f "$T/branches" ] && { cat "$T/branches"; exit 0; }
        [ -f "$T/no-default" ] && { echo "[{\"id\":\"br-preview-9\",\"name\":\"preview/feat/12-export\",\"default\":false}]"; exit 0; }
        echo "[{\"id\":\"br-preview-9\",\"name\":\"preview/feat/12-export\",\"default\":false},{\"id\":\"br-main-1\",\"name\":\"main\",\"default\":true},{\"id\":\"br-dev-3\",\"name\":\"dev\",\"default\":false}]" ;;
      "--yes neonctl@latest neon-auth enable --project-id quiet-wood-1 --branch br-main-1 --output json")
        [ -f "$T/integration-adds" ] && echo "NEON_AUTH_BASE_URL production" >> "$T/vercel"
        echo "{\"auth_provider\":\"better_auth\",\"base_url\":\"https://ep-main.neonauth.aws.neon.tech/neondb/auth\"}" ;;
      *) echo "unexpected call: npx $*" >&2; exit 1 ;;
    esac'
}
posted() { jq -e "$1" "$T/posted" >/dev/null 2>&1 || fail "expected Vercel to be sent a variable matching: $1"; }
# with_first_commit: the project is a repo whose first commit is on main of its origin, as github.sh leaves it.
with_first_commit() {
  git init -q --bare -b main "$T/origin.git"
  git init -q -b main
  git remote add origin "$T/origin.git"
  git add -A
  git commit -q -m "chore: scaffold monorepo skeleton"
  git push -q -u origin main
}
on_origin() { git --git-dir="$T/origin.git" "$@"; }

scenario "does nothing for a product whose purpose says it has no accounts"
a_product
printf '## What it will not do\n\n- **Have accounts.** Nobody signs in.\n' >> PURPOSE.md
run "$sign_in" myapp
expect_status 0
expect_output "sign-in skipped: PURPOSE.md says the product has no accounts"
[ ! -s "$T/calls" ] || fail "expected no outside call at all"
[ ! -e apps/web/src ] || fail "expected no file of the account module"

scenario "does nothing, and says why, while there is no PURPOSE.md to say whether people sign in"
a_product
rm PURPOSE.md
run "$sign_in" myapp
expect_status 0
expect_output "sign-in skipped: there is no PURPOSE.md"
[ ! -s "$T/calls" ] || fail "expected no outside call at all"
[ ! -e apps/web/src ] || fail "expected no file of the account module"

scenario "gives a product with accounts every file of the account module, the sign-in page and the end-to-end sign-in, and the package the module imports"
a_product
run "$sign_in" myapp
expect_status 0
while IFS= read -r file; do
  cmp -s "$seed/$file" "$file" || fail "expected $file to be the seed's"
done < <(cd "$seed" && find . -type f)
[ -f "$module/index.ts" ] && [ -f apps/web/src/proxy.ts ] || fail "expected the seed to hold the module's index and the proxy"
[ -f "$page/page.tsx" ] && [ -f "$page/link/route.ts" ] || fail "expected the seed to hold the sign-in page and the route a link returns to"
[ -f apps/web/e2e/sign-in-link.ts ] && [ -f apps/web/src/app/api/test/sign-in-link/route.ts ] \
  || fail "expected the seed to hold the end-to-end tests' sign-in and the route it gets a link from"
for function in sendSignInLink finishSignInLink signOut testSignInLink; do
  grep -q "export { $function }" "$module/index.ts" || fail "expected the account module to export $function"
done
expect_calls 1 "pnpm --filter web add @neondatabase/auth@0.7.0-beta"

scenario "copies the module before any outside call, so a login that fails leaves it in place"
a_product
echo "/v9/projects/myapp/env" > "$T/fail"
run "$sign_in" myapp
expect_failure
[ -f "$module/index.ts" ] || fail "expected the account module"
expect_call "pnpm --filter web add"
# The scaffold workflow reads this message as the proof that the script got as far as Vercel.
expect_output "cannot read the environment variables of the Vercel project 'myapp'"

scenario "stops when the package cannot be added, and adds it on the next run"
a_product
echo "pnpm --filter web add" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_no_call "vercel"
echo none > "$T/fail"
run "$sign_in" myapp
expect_status 0
jq -e '.dependencies["@neondatabase/auth"]' apps/web/package.json >/dev/null || fail "expected the package in apps/web/package.json"
[ "$(grep -c '^  core-js:' pnpm-workspace.yaml)" = 1 ] || fail "expected core-js ruled on once, got: $(cat pnpm-workspace.yaml)"

scenario "rules core-js's build out in the workspace's allowBuilds map, beside what the map already rules on"
a_product
run "$sign_in" myapp
expect_status 0
[ "$(cat pnpm-workspace.yaml)" = "$(printf 'packages:\n  - apps/*\n\nallowBuilds:\n  core-js: false\n  esbuild: true')" ] \
  || fail "expected core-js: false in the allowBuilds map, got: $(cat pnpm-workspace.yaml)"

scenario "gives a workspace with no allowBuilds map one that rules core-js's build out"
a_product
printf 'packages:\n  - apps/*\n' > pnpm-workspace.yaml
run "$sign_in" myapp
expect_status 0
[ "$(cat pnpm-workspace.yaml)" = "$(printf 'packages:\n  - apps/*\nallowBuilds:\n  core-js: false')" ] \
  || fail "expected an allowBuilds map with core-js: false, got: $(cat pnpm-workspace.yaml)"

scenario "rules on core-js's build when only another map, such as overrides, names core-js"
a_product
printf 'packages:\n  - apps/*\n\noverrides:\n  core-js: ^3\n\nallowBuilds:\n  esbuild: true\n' > pnpm-workspace.yaml
run "$sign_in" myapp
expect_status 0
grep -qxF '  core-js: false' pnpm-workspace.yaml || fail "expected core-js: false in the allowBuilds map, got: $(cat pnpm-workspace.yaml)"

scenario "replaces the placeholder pnpm writes for core-js's build with a ruling"
a_product
printf 'packages:\n  - apps/*\n\nallowBuilds:\n  core-js: set this to true or false\n  esbuild: true\n' > pnpm-workspace.yaml
run "$sign_in" myapp
expect_status 0
[ "$(cat pnpm-workspace.yaml)" = "$(printf 'packages:\n  - apps/*\n\nallowBuilds:\n  core-js: false\n  esbuild: true')" ] \
  || fail "expected the placeholder replaced by core-js: false, got: $(cat pnpm-workspace.yaml)"

scenario "keeps the project's own ruling on core-js's build"
a_product
printf 'packages:\n  - apps/*\n\nallowBuilds:\n  core-js: true\n' > pnpm-workspace.yaml
run "$sign_in" myapp
expect_status 0
[ "$(grep '^  core-js:' pnpm-workspace.yaml)" = "  core-js: true" ] || fail "expected the project's ruling alone, got: $(cat pnpm-workspace.yaml)"

scenario "leaves alone, on a second run, a file the project edited and one it deleted"
a_product
run "$sign_in" myapp
echo "// the project's own" > "$module/get-account.ts"
rm "$module/require-account.ts"
run "$sign_in" myapp
expect_status 0
[ "$(cat "$module/get-account.ts")" = "// the project's own" ] || fail "expected the edited file to be kept"
[ ! -e "$module/require-account.ts" ] || fail "expected the deleted file not to be put back"
expect_calls 1 "pnpm --filter web add"

scenario "copies no module into an app that has the package, as one that moved its module does, and commits nothing"
a_product
echo '{"dependencies":{"@neondatabase/auth":"0.7.0-beta"}}' > apps/web/package.json
with_first_commit
run "$sign_in" myapp
expect_status 0
[ ! -e apps/web/src ] || fail "expected no file of the account module"
expect_no_call "pnpm"
[ "$(on_origin rev-list --count main)" = 1 ] || fail "expected one commit on origin's main, got $(on_origin rev-list --count main)"

scenario "keeps a proxy the project already has"
a_product
mkdir -p apps/web/src
echo "// the project's own" > apps/web/src/proxy.ts
run "$sign_in" myapp
expect_status 0
[ "$(cat apps/web/src/proxy.ts)" = "// the project's own" ] || fail "expected the project's proxy to be kept"
[ -f "$module/index.ts" ] || fail "expected the account module"

scenario "commits the module, the page, the package and the ruling on core-js's build to main and pushes it, once the project has its first commit"
a_product
with_first_commit
echo "the owner's note" > notes.txt
run "$sign_in" myapp
expect_status 0
[ "$(on_origin log -1 --format=%s main)" = "feat: add the account module and sign-in page" ] || fail "expected origin's main to end with the module's commit"
on_origin cat-file -e "main:$module/index.ts" 2>/dev/null || fail "expected the module on origin's main"
on_origin cat-file -e "main:$page/page.tsx" 2>/dev/null || fail "expected the sign-in page on origin's main"
on_origin cat-file -e main:apps/web/e2e/sign-in-link.ts 2>/dev/null || fail "expected the end-to-end tests' sign-in on origin's main"
on_origin cat-file -e main:apps/web/src/proxy.ts 2>/dev/null || fail "expected the proxy on origin's main"
on_origin show main:apps/web/package.json | jq -e '.dependencies["@neondatabase/auth"]' >/dev/null || fail "expected the package on origin's main"
[ -n "$(on_origin show main:pnpm-lock.yaml)" ] || fail "expected the lockfile pnpm changed on origin's main"
on_origin show main:pnpm-workspace.yaml | grep -qxF '  core-js: false' || fail "expected the ruling on core-js's build on origin's main"
! on_origin cat-file -e main:notes.txt 2>/dev/null || fail "expected a file that is not the module's to stay out of the commit"

scenario "makes no second commit on a second run"
a_product
with_first_commit
run "$sign_in" myapp
run "$sign_in" myapp
expect_status 0
[ "$(on_origin rev-list --count main)" = 2 ] || fail "expected two commits on origin's main, got $(on_origin rev-list --count main)"

scenario "stops, with nothing copied or committed, when a branch other than main is checked out"
a_product
with_first_commit
git checkout -q -b feat/12-export
run "$sign_in" myapp
expect_failure
expect_output "check out main and run this script again"
[ ! -e apps/web/src ] || fail "expected no file of the account module"
[ "$(git rev-list --count HEAD)" = 1 ] || fail "expected no commit on the branch"
expect_no_call "pnpm"
expect_no_call "vercel"

scenario "stops when main cannot be pushed, and pushes it on the next run"
a_product
with_first_commit
git remote set-url origin "$T/nowhere.git"
run "$sign_in" myapp
expect_failure
expect_output "cannot push the account module to main"
expect_no_call "vercel"
git remote set-url origin "$T/origin.git"
run "$sign_in" myapp
expect_status 0
on_origin cat-file -e "main:$module/index.ts" 2>/dev/null || fail "expected the module on origin's main"

scenario "switches Neon Auth on for the production branch and sets the address and a secret in Vercel"
a_product
run "$sign_in" myapp
expect_status 0
expect_call "neon-auth enable --project-id quiet-wood-1 --branch br-main-1"
posted 'select(.key == "NEON_AUTH_BASE_URL" and .value == "https://ep-main.neonauth.aws.neon.tech/neondb/auth" and .target == ["production"])'
posted 'select(.key == "NEON_AUTH_COOKIE_SECRET" and .value == "'"$secret"'" and .type == "sensitive" and .target == ["production"])'
posted 'select(.key == "NEON_AUTH_COOKIE_SECRET" and .type == "sensitive" and .target == ["preview"])'
expect_output "sign-in ok: Neon Auth on"
expect_no_call "neonctl@latest auth"

scenario "never prints the secret, nor passes it as an argument"
a_product
run "$sign_in" myapp
expect_status 0
expect_no_output "$secret"
expect_no_call "$secret"

scenario "leaves a preview's auth address to Neon's integration, and never gives previews production's"
a_product
run "$sign_in" myapp
expect_status 0
[ "$(jq -c 'select(.key == "NEON_AUTH_BASE_URL") | .target' "$T/posted")" = '["production"]' ] \
  || fail "expected NEON_AUTH_BASE_URL to be set for production alone"
expect_output "NEON_AUTH_BASE_URL is not listed for preview: Neon's integration gives each preview its own"

scenario "changes nothing on a second run"
a_product
run "$sign_in" myapp
: > "$T/posted"
: > "$T/calls"
run "$sign_in" myapp
expect_status 0
[ ! -s "$T/posted" ] || fail "expected nothing to be sent to Vercel on the second run"
expect_no_call "PATCH"
expect_no_call "auth/domains -X POST"
expect_output "the production branch already signs people in by an emailed link and takes no password"
expect_output "the preview's branch preview/feat/12-export already signs people in by an emailed link and takes no password"
expect_output "NEON_AUTH_COOKIE_SECRET is already set for production"
expect_output "sign-in ok"

scenario "leaves alone an address Neon's integration already set, and sets only what is missing"
a_product
printf 'NEON_AUTH_BASE_URL production\nNEON_AUTH_BASE_URL preview\nNEON_AUTH_COOKIE_SECRET production\n' >> "$T/vercel"
run "$sign_in" myapp
expect_status 0
[ "$(jq -r '"\(.key) \(.target[0])"' "$T/posted")" = "NEON_AUTH_COOKIE_SECRET preview" ] \
  || fail "expected only the preview's secret to be sent to Vercel"
expect_output "NEON_AUTH_BASE_URL is listed for preview"

scenario "leaves alone an address Neon's integration adds as auth is switched on"
a_product
touch "$T/integration-adds"
run "$sign_in" myapp
expect_status 0
[ -z "$(jq -r 'select(.key == "NEON_AUTH_BASE_URL") | .key' "$T/posted")" ] \
  || fail "expected the address the integration added not to be sent to Vercel again"
expect_output "NEON_AUTH_BASE_URL is already set for production"
expect_output "sign-in ok"

scenario "stops when Vercel's variables cannot be read once sign-in is on"
a_product
touch "$T/second-read-fails"
run "$sign_in" myapp
expect_failure
expect_output "from Vercel now that sign-in is on"
[ ! -s "$T/posted" ] || fail "expected nothing to be sent to Vercel"
expect_no_output "sign-in ok"

scenario "starts the Neon sign-in when nobody is signed in"
a_product
rm "$T/signed-in"
run "$sign_in" myapp
expect_status 0
expect_output "approve the Neon sign-in in the browser"
expect_call "npx --yes neonctl@latest auth"

scenario "stops before switching anything on when Vercel's variables cannot be read"
a_product
echo "/v9/projects/myapp/env" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "cannot read the environment variables of the Vercel project 'myapp'"
expect_no_call "neon-auth enable"
expect_no_output "sign-in ok"

scenario "stops before switching anything on when the Neon project's id cannot be read"
a_product
echo "actions/variables/NEON_PROJECT_ID" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "cannot read the variable NEON_PROJECT_ID of owner/myapp; run database-key.sh first"
expect_no_call "neonctl"

scenario "stops when GitHub cannot say who is signed in"
a_product
echo "api user" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "cannot ask GitHub who is signed in"
expect_no_call "neonctl"

scenario "stops when the Neon sign-in fails"
a_product
rm "$T/signed-in"
echo "neonctl@latest auth" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_no_call "neon-auth enable"
expect_no_output "sign-in ok"

scenario "stops when Neon's branches cannot be listed"
a_product
echo "branches list" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "cannot list the branches of project 'quiet-wood-1'"
expect_no_call "neon-auth enable"

scenario "stops when Neon names no production branch"
a_product
touch "$T/no-default"
run "$sign_in" myapp
expect_failure
expect_output "Neon names no default branch"
expect_no_call "neon-auth enable"

scenario "prints the clicks, and sets no variable, when Neon fails to switch sign-in on"
a_product
echo "neon-auth enable" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon would not switch sign-in on for this database"
expect_output "$(printf '\n  https://console.neon.tech/app/projects/quiet-wood-1/branches/br-main-1\n  ')"
expect_output "click    Enable Auth"
[ ! -s "$T/posted" ] || fail "expected nothing to be sent to Vercel"
expect_no_output "sign-in ok"

scenario "stops when Vercel rejects a variable"
a_product
echo "env -X POST" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Vercel rejected NEON_AUTH_BASE_URL for production"
expect_no_output "sign-in ok"

scenario "stops, with nothing sent to Vercel as a secret, when no secret can be generated"
a_product
echo "openssl rand" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "could not generate NEON_AUTH_COOKIE_SECRET"
expect_no_output "set NEON_AUTH_COOKIE_SECRET"
expect_no_output "sign-in ok"

scenario "does not take Vercel's word that a variable was added"
a_product
touch "$T/vercel-forgets"
run "$sign_in" myapp
expect_failure
expect_output "Vercel does not list NEON_AUTH_BASE_URL production after it was set"
expect_no_output "sign-in ok"

scenario "switches the emailed link on and the password off for the production branch, and reads both back"
a_product
run "$sign_in" myapp
expect_status 0
expect_call "api /projects/quiet-wood-1/branches/br-main-1/auth/plugins/magic-link -X PATCH -F enabled=true"
expect_call "api /projects/quiet-wood-1/branches/br-main-1/auth/email_and_password -X PATCH -F enabled=false"
[ "$(cat "$T/settings-br-main-1")" = "true false" ] || fail "expected Neon to hold the link on and the password off for production"
expect_output "the production branch now signs people in by an emailed link and takes no password"
expect_output "sign-in ok: Neon Auth on, by emailed link and no password"

scenario "sets both on each preview's branch too, and on no other branch"
a_product
run "$sign_in" myapp
expect_status 0
expect_call "api /projects/quiet-wood-1/branches/br-preview-9/auth/plugins/magic-link -X PATCH -F enabled=true"
expect_call "api /projects/quiet-wood-1/branches/br-preview-9/auth/email_and_password -X PATCH -F enabled=false"
expect_output "the preview's branch preview/feat/12-export now signs people in by an emailed link and takes no password"
expect_no_call "br-dev-3"

scenario "changes only the branch whose settings are not yet so"
a_product
echo "true false" > "$T/settings-br-main-1"
run "$sign_in" myapp
expect_status 0
expect_no_call "br-main-1/auth/plugins/magic-link"
expect_no_call "br-main-1/auth/email_and_password"
expect_call "br-preview-9/auth/plugins/magic-link -X PATCH"

scenario "switches the password off on a branch that already has the link on"
a_product
echo "true true" > "$T/settings-br-main-1"
run "$sign_in" myapp
expect_status 0
expect_call "br-main-1/auth/email_and_password -X PATCH -F enabled=false"
[ "$(cat "$T/settings-br-main-1")" = "true false" ] || fail "expected the password to be off for production"

scenario "stops, with nothing changed, when Neon will not show the settings"
a_product
echo "auth/plugins" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon would not show the sign-in settings of the production branch (br-main-1)"
expect_no_call "PATCH"
[ ! -s "$T/posted" ] || fail "expected nothing to be sent to Vercel"
expect_no_output "sign-in ok"

scenario "stops when Neon fails to switch the link on"
a_product
echo "magic-link -X PATCH" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon failed to switch Magic Link on for the production branch (br-main-1)"
expect_no_output "sign-in ok"

scenario "stops, and says a password still works, when Neon fails to switch the password off"
a_product
echo "email_and_password" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon failed to switch email and password off for the production branch (br-main-1), so anyone can still sign up there with a password"
expect_no_output "sign-in ok"

scenario "does not take Neon's word that the settings were changed"
a_product
touch "$T/neon-keeps-settings"
run "$sign_in" myapp
expect_failure
expect_output "Neon does not show Magic Link on and email and password off for the production branch (br-main-1) after they were set"
expect_no_output "sign-in ok"

scenario "stops when the settings cannot be read back from Neon"
a_product
touch "$T/read-back-fails"
run "$sign_in" myapp
expect_failure
expect_output "cannot read the sign-in settings of the production branch (br-main-1) back from Neon"
expect_no_output "sign-in ok"

scenario "has finished production when Neon rejects a preview's branch"
a_product
echo "br-preview-9/auth/plugins/magic-link" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon failed to switch Magic Link on for the preview's branch preview/feat/12-export (br-preview-9)"
[ "$(cat "$T/settings-br-main-1")" = "true false" ] || fail "expected production to sign people in by link"
grep -qxF "NEON_AUTH_COOKIE_SECRET production" "$T/vercel" || fail "expected the variables to be set"
expect_no_output "sign-in ok"

three_previews() {
  jq -nc '[{id: "br-main-1", name: "main", default: true}, {id: "br-preview-7", name: "preview/feat/7-first"},
    {id: "br-preview-8", name: "preview/feat/8-made-before-auth"}, {id: "br-preview-9", name: "preview/feat/9-last"}]
    | map({default: false} + .)' > "$T/branches"
  echo "br-preview-8" > "$T/no-auth"
}

scenario "passes over a preview's branch that has no Neon Auth, says which and why, and sets the ones around it"
a_product
three_previews
run "$sign_in" myapp
expect_status 0
expect_output "passed over the preview's branch preview/feat/8-made-before-auth (br-preview-8): it has no Neon Auth, so nobody can sign in there"
[ "$(cat "$T/settings-br-preview-7")" = "true false" ] || fail "expected the preview's branch before it to sign people in by link"
[ "$(cat "$T/settings-br-preview-9")" = "true false" ] || fail "expected the preview's branch after it to sign people in by link"
expect_no_call "br-preview-8/auth"
expect_output "sign-in ok"

scenario "stops when Neon will not say whether a preview's branch has Neon Auth"
a_product
three_previews
echo "neon-auth status --project-id quiet-wood-1 --branch br-preview-8" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon would not say whether the preview's branch preview/feat/8-made-before-auth (br-preview-8) has Neon Auth"
expect_no_call "br-preview-8/auth"
expect_no_call "br-preview-9/auth"
expect_no_output "sign-in ok"

scenario "still stops at a preview's branch that has Neon Auth when Neon will not show its settings"
a_product
three_previews
echo "br-preview-9/auth/plugins" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon would not show the sign-in settings of the preview's branch preview/feat/9-last (br-preview-9)"
expect_no_output "sign-in ok"

scenario "adds the production address to the addresses Neon Auth trusts when the list lacks it, and reads the list back"
a_product
echo "https://other.example" > "$T/domains"
run "$sign_in" myapp
expect_status 0
expect_call "api /projects/quiet-wood-1/branches/br-main-1/auth/domains -X POST -f domain=https://myapp.example -f auth_provider=better_auth"
expect_calls 1 "auth/domains -X POST"
[ "$(grep -cxF -- "npx --yes neonctl@latest api /projects/quiet-wood-1/branches/br-main-1/auth/domains" "$T/calls")" = 2 ] \
  || fail "expected the list to be read before the address is added, and again after"
[ "$(cat "$T/domains")" = "$(printf 'https://other.example\nhttps://myapp.example')" ] || fail "expected Neon to trust the production address beside the one it held"
expect_output "Neon Auth now trusts the production address https://myapp.example"
expect_output "sign-in ok"

scenario "leaves alone a list that holds the production address"
a_product
printf 'https://other.example\nhttps://myapp.example\n' > "$T/domains"
run "$sign_in" myapp
expect_status 0
expect_no_call "auth/domains -X POST"
expect_output "Neon Auth already trusts the production address https://myapp.example"
expect_output "sign-in ok"

scenario "stops before switching anything on when the production address cannot be read"
a_product
echo "actions/variables/PRODUCTION_URL" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "cannot read the variable PRODUCTION_URL of owner/myapp; run vercel.sh first"
expect_no_call "neonctl"

scenario "stops before switching anything on when there is no production address yet"
a_product
touch "$T/no-address"
run "$sign_in" myapp
expect_failure
expect_output "the variable PRODUCTION_URL of owner/myapp is empty; run vercel.sh first"
expect_no_call "neonctl"

scenario "stops, with nothing added and no variable set, when Neon will not show the addresses it trusts"
a_product
echo "auth/domains" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon would not show the addresses the production branch (br-main-1) trusts"
expect_no_call "auth/domains -X POST"
[ ! -s "$T/posted" ] || fail "expected nothing to be sent to Vercel"
expect_no_output "sign-in ok"

scenario "stops, and says nobody can sign in, when Neon rejects the production address"
a_product
echo "auth/domains -X POST" > "$T/fail"
run "$sign_in" myapp
expect_failure
expect_output "Neon failed to trust the production address https://myapp.example, so nobody can sign in there"
[ ! -s "$T/posted" ] || fail "expected nothing to be sent to Vercel"
expect_no_output "sign-in ok"

scenario "does not take Neon's word that the address was added"
a_product
touch "$T/neon-forgets-domain"
run "$sign_in" myapp
expect_failure
expect_output "Neon does not list the production address https://myapp.example as trusted after it was added"
expect_no_output "sign-in ok"

scenario "stops when the addresses Neon trusts cannot be read back"
a_product
touch "$T/domains-read-back-fails"
run "$sign_in" myapp
expect_failure
expect_output "cannot read the addresses the production branch (br-main-1) trusts back from Neon"
expect_no_output "sign-in ok"
