#!/usr/bin/env bash
# Gives the app its account module, sign-in page and end-to-end sign-in, switches Neon Auth on with the app's address trusted, and sets Vercel's variables.
# Usage: sign-in.sh [name]   (name defaults to the directory name; run after vercel.sh and database-key.sh)
#        Copies templates/accounts into the app, adds @neondatabase/auth to it, rules on core-js's build in
#        pnpm-workspace.yaml, and commits all three to main.
#        Sets NEON_AUTH_BASE_URL and NEON_AUTH_COOKIE_SECRET on the Vercel project.
#        Does nothing for a product whose PURPOSE.md says it has no accounts.
#        Safe to re-run: an app that has @neondatabase/auth, a branch that has auth, an address Neon trusts, a
#        variable Vercel lists and settings already so are left alone.
set -euo pipefail
. "$(dirname "$0")/present.sh"

name="${1:-$(basename "$PWD")}"
vc() { npx --yes vercel@latest "$@"; }
neon() { npx --yes neonctl@latest "$@"; }

if [ ! -f PURPOSE.md ]; then
  mark needs-owner "sign-in skipped: there is no PURPOSE.md, so nobody has said whether people sign in. Run the purpose skill, then this script again."
  exit 0
fi
# A product has accounts unless its PURPOSE.md says not, and keeps them in the database it already has.
if grep -qF -- '- **Have accounts.**' PURPOSE.md; then
  mark done "sign-in skipped: PURPOSE.md says the product has no accounts"
  exit 0
fi

# has_package <package.json text>: whether it lists @neondatabase/auth. The package marks an app given the account
# module, because a project may have moved or deleted the module itself.
has_package() { [[ "$1" == *'"@neondatabase/auth"'* ]]; }
in_commit() { has_package "$(git show "$1:apps/web/package.json" 2>/dev/null)"; }
has_first_commit() { git rev-parse --quiet --verify HEAD >/dev/null 2>&1; }
seed="$(cd "$(dirname "$0")/../templates/accounts" && pwd)"
# seeded: the path in the app of each file the seed holds.
seeded() { (cd "$seed" && find . -type f | sed 's|^\./||'); }

# github.sh made the first commit before this step, so the module gets a commit of its own, on main.
# Before there is a commit, the first one carries it.
if has_first_commit && ! in_commit HEAD && [ "$(git symbolic-ref --short HEAD 2>/dev/null)" != main ]; then
  echo "the account module is committed to main, and another branch is checked out; check out main and run this script again"
  exit 1
fi
# Before any outside call, so the app has the module even when a login below fails.
if ! has_package "$(cat apps/web/package.json)"; then
  seeded | while IFS= read -r file; do
    [ ! -e "$file" ] || continue
    mkdir -p "$(dirname "$file")"
    cp "$seed/$file" "$file"
  done
  echo "copied the account module, the sign-in page and the end-to-end tests' sign-in into apps/web"
  # The package brings in core-js, whose build script pnpm 11 and later stop the install on until allowBuilds rules on
  # it (#958). The script only prints a request for donations, so it is ruled out. The placeholder pnpm writes for a
  # build it stopped on, `core-js: set this to true or false`, is no ruling and is replaced.
  if ! awk '/^allowBuilds:$/ { map = 1; next } /^[^ ]/ { map = 0 } map && /^  core-js: (true|false)$/' pnpm-workspace.yaml | grep -q .; then
    awk '/^allowBuilds:$/ { print; print "  core-js: false"; map = 1; found = 1; next } /^[^ ]/ { map = 0 }
      map && /^  core-js:/ { next } { print } END { if (!found) printf "allowBuilds:\n  core-js: false\n" }' \
      pnpm-workspace.yaml > pnpm-workspace.yaml.new
    mv pnpm-workspace.yaml.new pnpm-workspace.yaml
  fi
  # The version the module was tested with: the package is in beta, and a newer one may change `getSession()`, its
  # middleware or its tables under a module no project has checked.
  pnpm --filter web add "@neondatabase/auth@0.7.0-beta"
fi
if has_first_commit; then
  if ! in_commit HEAD; then
    files=(apps/web/package.json pnpm-lock.yaml pnpm-workspace.yaml)
    while IFS= read -r file; do [ ! -e "$file" ] || files+=("$file"); done < <(seeded)
    git add -- "${files[@]}"
    git commit -q -m "feat: add the account module and sign-in page" -- "${files[@]}"
  fi
  in_commit origin/main || git push -q origin main \
    || { echo "cannot push the account module to main; pull what main has gained and run this script again"; exit 1; }
fi

# Read before anything is switched on, so a Vercel login that cannot see the project stops the
# script with nothing changed. listed <variable> <environment>: whether Vercel lists it there.
envs() { vc api "/v9/projects/$name/env" --raw 2>/dev/null | tail -1 | jq -c '[.envs[] | {key, target: ([.target] | flatten)}]'; }
listed() { jq -e --arg key "$1" --arg target "$2" 'any(.[]; .key == $key and (.target | index($target)))' <<<"$vars" >/dev/null; }
vars=$(envs) || { echo "cannot read the environment variables of the Vercel project '$name': sign in to Vercel and re-run"; exit 1; }

owner=$(gh api user --jq .login) || { echo "cannot ask GitHub who is signed in: sign in to gh and re-run"; exit 1; }
project=$(gh api "repos/$owner/$name/actions/variables/NEON_PROJECT_ID" --jq .value) \
  || { echo "cannot read the variable NEON_PROJECT_ID of $owner/$name; run database-key.sh first"; exit 1; }
[ -n "$project" ] || { echo "the variable NEON_PROJECT_ID of $owner/$name is empty; run database-key.sh first"; exit 1; }
address=$(gh api "repos/$owner/$name/actions/variables/PRODUCTION_URL" --jq .value) \
  || { echo "cannot read the variable PRODUCTION_URL of $owner/$name; run vercel.sh first"; exit 1; }
[ -n "$address" ] || { echo "the variable PRODUCTION_URL of $owner/$name is empty; run vercel.sh first"; exit 1; }

# As database-key.sh does: `me` is the one command that never starts the sign-in itself.
if ! neon me >/dev/null 2>&1; then
  owner_block <<<"approve the Neon sign-in in the browser (sign in the way the Vercel account does)"
  neon auth
fi
branches=$(neon branches list --project-id "$project" --output json) \
  || { echo "the Neon login cannot list the branches of project '$project'; sign in as the account Vercel created the database for and re-run"; exit 1; }
branch=$(jq -r '[.[] | select(.default)][0].id // empty' <<<"$branches")
[ -n "$branch" ] || { echo "Neon names no default branch in project '$project', so there is no production branch to switch sign-in on for"; exit 1; }

# The CLI sends POST /projects/{id}/branches/{id}/auth with {"auth_provider":"better_auth"}, and
# for a branch that already has auth (409) reads what is there instead (neonctl 9.6.0).
if ! auth=$(neon neon-auth enable --project-id "$project" --branch "$branch" --output json); then
  owner_block <<NOTE
Switch sign-in on in the browser: Neon would not switch sign-in on for this database.
https://console.neon.tech/app/projects/$project/branches/$branch
   (or, from Vercel: Storage → $name → Open in Neon → Branches → the default branch)
   find     Auth
   click    Enable Auth
Then run this script again: it confirms the click and sets the variables.
NOTE
  exit 1
fi
url=$(jq -r 'if type == "array" then .[0] else . end | .base_url // empty' <<<"$auth")
[ -n "$url" ] || { echo "Neon switched sign-in on but gave no auth address; run this script again"; exit 1; }
echo "Neon Auth is on for the production branch ($branch): $url"

# settings <branch id>: "<Magic Link on> <email and password on>", as Neon holds them. The CLI has
# no command that changes Magic Link, so its `api` command sends each request with the login the
# CLI holds; it prints Neon's JSON and fails when Neon rejects the request (neonctl 9.6.3).
settings() { neon api "/projects/$project/branches/$1/auth/plugins" | jq -r '"\(.magic_link.enabled) \(.email_and_password.enabled)"'; }
# People sign in by an emailed link and never by a password (decisions S342a).
# by_link_only <branch id> <its name in a sentence>: sets the two, then reads them back rather than trust Neon's answer.
by_link_only() {
  local now
  now=$(settings "$1") || { echo "Neon would not show the sign-in settings of $2 ($1); run this script again"; exit 1; }
  if [ "$now" = "true false" ]; then
    echo "$2 already signs people in by an emailed link and takes no password"
    return
  fi
  neon api "/projects/$project/branches/$1/auth/plugins/magic-link" -X PATCH -F enabled=true >/dev/null \
    || { echo "Neon failed to switch Magic Link on for $2 ($1); run this script again"; exit 1; }
  neon api "/projects/$project/branches/$1/auth/email_and_password" -X PATCH -F enabled=false >/dev/null \
    || { echo "Neon failed to switch email and password off for $2 ($1), so anyone can still sign up there with a password; run this script again"; exit 1; }
  now=$(settings "$1") || { echo "cannot read the sign-in settings of $2 ($1) back from Neon; run this script again"; exit 1; }
  [ "$now" = "true false" ] \
    || { echo "Neon does not show Magic Link on and email and password off for $2 ($1) after they were set; run this script again"; exit 1; }
  echo "$2 now signs people in by an emailed link and takes no password"
}
# Before the variables, so that a product whose address is set already takes no password.
by_link_only "$branch" "the production branch"

# Neon Auth rejects a sign-in from an address production's branch does not trust, and trusts none
# by default. The one address is added, and no pattern: a preview signs people in without one.
# trusted: the addresses the production branch trusts, one a line.
trusted() { neon api "/projects/$project/branches/$branch/auth/domains" | jq -r '.domains[].domain'; }
domains=$(trusted) || { echo "Neon would not show the addresses the production branch ($branch) trusts; run this script again"; exit 1; }
if grep -qxF -- "$address" <<<"$domains"; then
  echo "Neon Auth already trusts the production address $address"
else
  neon api "/projects/$project/branches/$branch/auth/domains" -X POST -f "domain=$address" -f auth_provider=better_auth >/dev/null \
    || { echo "Neon failed to trust the production address $address, so nobody can sign in there; run this script again"; exit 1; }
  domains=$(trusted) || { echo "cannot read the addresses the production branch ($branch) trusts back from Neon; run this script again"; exit 1; }
  grep -qxF -- "$address" <<<"$domains" \
    || { echo "Neon does not list the production address $address as trusted after it was added, so nobody can sign in there; run this script again"; exit 1; }
  echo "Neon Auth now trusts the production address $address"
fi

# Read again: once auth is on, Neon's integration may add the address itself, and Vercel rejects
# a variable it already lists.
vars=$(envs) || { echo "cannot read the environment variables of '$name' from Vercel now that sign-in is on; run this script again"; exit 1; }

add() { vc api "/v10/projects/$name/env" -X POST --input - --raw >/dev/null 2>&1; }

# The address is set for production only. A preview has auth of its own, on its own database
# branch, and Neon's integration gives it that address when it builds; production's address set
# here for previews would have every pull request's tests sign users up in production.
if listed NEON_AUTH_BASE_URL production; then
  echo "NEON_AUTH_BASE_URL is already set for production"
else
  jq -n --arg value "$url" '{key: "NEON_AUTH_BASE_URL", value: $value, type: "encrypted", target: ["production"]}' | add \
    || { echo "Vercel rejected NEON_AUTH_BASE_URL for production; run this script again"; exit 1; }
  echo "set NEON_AUTH_BASE_URL for production"
fi
if listed NEON_AUTH_BASE_URL preview; then
  echo "NEON_AUTH_BASE_URL is listed for preview: each preview gets the address of its own database branch"
else
  echo "NEON_AUTH_BASE_URL is not listed for preview: Neon's integration gives each preview its own when it builds (.tinyfactory/manual-steps.md)"
fi

# A secret for each, so the one that previews hold, where unreviewed code runs, signs nothing
# production accepts. It goes from openssl to Vercel through pipes alone: no variable,
# no argument, no file. "sensitive" means Vercel never shows it again either.
for target in production preview; do
  if listed NEON_AUTH_COOKIE_SECRET "$target"; then
    echo "NEON_AUTH_COOKIE_SECRET is already set for $target"
    continue
  fi
  openssl rand -base64 32 | tr -d '\n' \
    | jq -Rc --arg target "$target" '{key: "NEON_AUTH_COOKIE_SECRET", value: ., type: "sensitive", target: [$target]}' | add \
    || { echo "could not generate NEON_AUTH_COOKIE_SECRET, or Vercel rejected it, for $target; run this script again"; exit 1; }
  echo "set NEON_AUTH_COOKIE_SECRET for $target (generated, shown nowhere)"
done

# Vercel's answer to an add is not trusted: the list is read again.
vars=$(envs) || { echo "cannot read the environment variables of '$name' back from Vercel; run this script again"; exit 1; }
for wanted in "NEON_AUTH_BASE_URL production" "NEON_AUTH_COOKIE_SECRET production" "NEON_AUTH_COOKIE_SECRET preview"; do
  # shellcheck disable=SC2086
  listed $wanted || { echo "Vercel does not list $wanted after it was set; run this script again"; exit 1; }
done

# A preview's branch copied production's settings on the day it was made, so each is set as well.
# Last, so that a preview's branch Neon rejects leaves production complete. Vercel's integration
# names a preview's branch `preview/<git branch>`. On descriptor 3, so that npx cannot read the
# list as its own input.
while IFS=$'\t' read -r id preview <&3; do
  [ -n "$id" ] || continue
  # For a branch with no auth, `status` prints this sentence and no JSON, and succeeds; it fails
  # when Neon answers anything but "there is none" (neonctl 9.6.3).
  auth=$(neon neon-auth status --project-id "$project" --branch "$id" --output json) \
    || { echo "Neon would not say whether the preview's branch $preview ($id) has Neon Auth; run this script again"; exit 1; }
  # A branch made before Neon Auth was on has none, and is passed over.
  if grep -qF 'Neon Auth is not configured for this branch' <<<"$auth"; then
    echo "passed over the preview's branch $preview ($id): it has no Neon Auth, so nobody can sign in there, by a password or otherwise"
    continue
  fi
  by_link_only "$id" "the preview's branch $preview"
done 3< <(jq -r '.[] | select(.name // "" | startswith("preview/")) | [.id, .name] | @tsv' <<<"$branches")
mark done "sign-in ok: Neon Auth on, by emailed link and no password, the production address trusted, NEON_AUTH_BASE_URL and NEON_AUTH_COOKIE_SECRET set on Vercel project '$name'"
