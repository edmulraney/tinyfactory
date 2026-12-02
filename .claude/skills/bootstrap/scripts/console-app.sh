#!/usr/bin/env bash
# Creates the factory console's GitHub App, installs it here only, and gives production on Vercel what its sign-in needs.
# Usage: console-app.sh [name]   (name defaults to the directory name; run after vercel.sh)
#        Sets CONSOLE_GITHUB_CLIENT_ID, CONSOLE_GITHUB_CLIENT_SECRET and CONSOLE_COOKIE_SECRET for production on the Vercel project.
#        Safe to re-run: makes no app when Vercel lists both of the app's variables, and adds only a variable Vercel does not list.
set -euo pipefail
. "$(dirname "$0")/present.sh"
. "$(dirname "$0")/github-app.sh"

name="${1:-$(basename "$PWD")}"
vc() { npx --yes vercel@latest "$@"; }

# Read before an app is made, so that a login that cannot see the project stops here with nothing changed.
# listed <variable>: whether Vercel lists it for production.
envs() { vc api "/v9/projects/$name/env" --raw 2>/dev/null | tail -1 | jq -c '[.envs[] | {key, target: ([.target] | flatten)}]'; }
listed() { jq -e --arg key "$1" 'any(.[]; .key == $key and (.target | index("production")))' <<<"$vars" >/dev/null; }
vars=$(envs) || { echo "cannot read the environment variables of the Vercel project '$name': sign in to Vercel and re-run"; exit 1; }

owner=$(gh api user --jq .login) || { echo "cannot ask GitHub who is signed in: sign in to gh and re-run"; exit 1; }
repo="$owner/$name"
address=$(gh variable get PRODUCTION_URL -R "$repo") \
  || { echo "cannot read the variable PRODUCTION_URL of $repo; run vercel.sh first"; exit 1; }
[ -n "$address" ] || { echo "the variable PRODUCTION_URL of $repo is empty; run vercel.sh first"; exit 1; }

# The console's variables are set for production alone (decisions S935d).
# add: posts the variable Vercel's API takes on standard input.
add() { vc api "/v10/projects/$name/env" -X POST --input - --raw >/dev/null 2>&1; }

if listed CONSOLE_GITHUB_CLIENT_ID && listed CONSOLE_GITHUB_CLIENT_SECRET; then
  echo "the console's app is made already: Vercel lists its client ID and client secret for production"
elif listed CONSOLE_GITHUB_CLIENT_ID || listed CONSOLE_GITHUB_CLIENT_SECRET; then
  echo "Vercel lists only one of CONSOLE_GITHUB_CLIENT_ID and CONSOLE_GITHUB_CLIENT_SECRET for production, left by a run that stopped."
  echo "Delete the console's app at https://github.com/settings/apps and that variable in the Vercel project's settings, then re-run."
  exit 1
else
  # An app of its own (decisions S935b), asking once for what every part of the console needs (decisions S935c).
  manifest=$(jq -cn --arg name "$(cut -c1-34 <<<"$name-console")" --arg url "https://github.com/$repo" --arg callback "$address/factory/callback" '{
    name: $name, url: $url, public: false,
    description: "Signs the repo owner in to the factory console, which acts in their name.",
    hook_attributes: {url: $url, active: false},
    callback_urls: [$callback],
    default_permissions: {issues: "write", pull_requests: "write", contents: "read", actions: "read", actions_variables: "read"},
    default_events: []
  }')
  create_app "$manifest" "Create the console's app in the browser: open the link and click Create GitHub App."
  install_here "$repo" "$manifest"
  # The app's key is kept nowhere (decisions S935b). The secret goes to Vercel through a pipe, never an argument.
  printf '%s' "$client_secret" | jq -Rc '{key: "CONSOLE_GITHUB_CLIENT_SECRET", value: ., type: "sensitive", target: ["production"]}' | add \
    || { echo "Vercel rejected CONSOLE_GITHUB_CLIENT_SECRET for production"; exit 1; }
  jq -nc --arg value "$client_id" '{key: "CONSOLE_GITHUB_CLIENT_ID", value: $value, type: "encrypted", target: ["production"]}' | add \
    || { echo "Vercel rejected CONSOLE_GITHUB_CLIENT_ID for production"; exit 1; }
  stored=1
  echo "made the console's app '$slug', installed on $repo alone; its client ID and client secret are set for production"
fi

# As sign-in.sh's cookie secret: from openssl to Vercel through pipes alone, and Vercel never shows it again.
if listed CONSOLE_COOKIE_SECRET; then
  echo "CONSOLE_COOKIE_SECRET is already set for production"
else
  openssl rand -base64 32 | tr -d '\n' \
    | jq -Rc '{key: "CONSOLE_COOKIE_SECRET", value: ., type: "sensitive", target: ["production"]}' | add \
    || { echo "could not generate CONSOLE_COOKIE_SECRET, or Vercel rejected it, for production; run this script again"; exit 1; }
  echo "set CONSOLE_COOKIE_SECRET for production (generated, shown nowhere)"
fi

# Vercel's answer to an add is not trusted: the list is read again.
vars=$(envs) || { echo "cannot read the environment variables of '$name' back from Vercel; run this script again"; exit 1; }
for wanted in CONSOLE_GITHUB_CLIENT_ID CONSOLE_GITHUB_CLIENT_SECRET CONSOLE_COOKIE_SECRET; do
  listed "$wanted" || { echo "Vercel does not list $wanted for production after it was set; run this script again"; exit 1; }
done
mark done "console app ok: CONSOLE_GITHUB_CLIENT_ID, CONSOLE_GITHUB_CLIENT_SECRET and CONSOLE_COOKIE_SECRET are set for production on Vercel project '$name'"
