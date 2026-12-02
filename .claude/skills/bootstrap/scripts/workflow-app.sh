#!/usr/bin/env bash
# Creates a GitHub App that can write this repo's files, workflows included, installs it here only and stores its key.
# Usage: workflow-app.sh [name]   (name defaults to the directory name; run after github.sh)
#        Stores the secret WORKFLOW_APP_PRIVATE_KEY and the variables WORKFLOW_APP_CLIENT_ID and WORKFLOW_APP_SLUG.
#        Safe to re-run: skips making an app when all three exist, and still checks the ruleset's bypass list.
#        FORCE=1 makes a new app; delete the old one at https://github.com/settings/apps.
set -euo pipefail
. "$(dirname "$0")/present.sh"
. "$(dirname "$0")/github-app.sh"

name="${1:-$(basename "$PWD")}"
owner=$(gh api user --jq .login)
repo="$owner/$name"

# pass_ruleset <slug>: puts the app on the bypass list of the ruleset on main, when there is one.
# Where GitHub locks main with the ruleset github.sh sets, it would reject the installer's push.
pass_ruleset() {
  local rulesets id app ruleset
  if ! rulesets=$(gh api "repos/$repo/rulesets" 2>&1); then
    # GitHub answers 403 where the plan has no rulesets, so main has none (free-tier entry 7).
    grep -q 'HTTP 403' <<<"$rulesets" && return 0
    echo "cannot read the rulesets of $repo, so the app may be rejected on main; re-run: $rulesets"; exit 1
  fi
  id=$(jq -r '[.[] | select(.name == "main is merge-only")][0].id // empty' <<<"$rulesets")
  [ -n "$id" ] || return 0
  app=$(gh api "apps/$1" --jq .id) || { echo "cannot read the id of the app '$1'; re-run"; exit 1; }
  ruleset=$(gh api "repos/$repo/rulesets/$id") || { echo "cannot read the ruleset on main of $repo; re-run"; exit 1; }
  if jq -e --argjson app "$app" 'any(.bypass_actors[]?; .actor_type == "Integration" and .actor_id == $app)' <<<"$ruleset" >/dev/null; then
    return 0
  fi
  jq --argjson app "$app" '{bypass_actors: ((.bypass_actors // []) + [{actor_id: $app, actor_type: "Integration", bypass_mode: "always"}])}' <<<"$ruleset" \
    | gh api -X PUT "repos/$repo/rulesets/$id" --input - >/dev/null \
    || { echo "cannot put the app '$1' on the bypass list of the ruleset on main of $repo, so its push would be rejected; re-run"; exit 1; }
  echo "the ruleset on main lets '$1' push: the installer's commit is not rejected"
}

# Read on their own lines so that a login that cannot read them stops here, before an app is made.
secrets=$(gh secret list -R "$repo" --json name --jq '.[].name') \
  || { echo "cannot read the secrets of $repo: sign in to gh as an admin of the repo and re-run"; exit 1; }
variables=$(gh variable list -R "$repo" --json name --jq '.[].name') \
  || { echo "cannot read the variables of $repo: sign in to gh as an admin of the repo and re-run"; exit 1; }
if [ "${FORCE:-}" != 1 ] && grep -qx WORKFLOW_APP_PRIVATE_KEY <<<"$secrets" \
  && grep -qx WORKFLOW_APP_CLIENT_ID <<<"$variables" && grep -qx WORKFLOW_APP_SLUG <<<"$variables"; then
  slug=$(gh api "repos/$repo/actions/variables/WORKFLOW_APP_SLUG" --jq .value) || { echo "cannot read the variable WORKFLOW_APP_SLUG of $repo; re-run"; exit 1; }
  pass_ruleset "$slug"
  mark done "workflow app ok: secret WORKFLOW_APP_PRIVATE_KEY and variables WORKFLOW_APP_CLIENT_ID, WORKFLOW_APP_SLUG already set (FORCE=1 to replace them)"
  exit 0
fi
# install-workflows.yml writes workflow files with this app's token, which a workflow's own token cannot (decisions W5).
manifest=$(jq -cn --arg name "$(cut -c1-34 <<<"$name-workflows")" --arg url "https://github.com/$repo" '{
  name: $name, url: $url, public: false,
  description: "Installs workflow changes the repo owner has approved. Used only by install-workflows.yml.",
  hook_attributes: {url: $url, active: false},
  default_permissions: {contents: "write", workflows: "write"},
  default_events: []
}')
create_app "$manifest" "Create the app in the browser: open the link and click Create GitHub App."
install_here "$repo" "$manifest"

gh variable set WORKFLOW_APP_CLIENT_ID -R "$repo" --body "$client_id"
gh variable set WORKFLOW_APP_SLUG -R "$repo" --body "$slug"
# Piped to gh, so the key is never printed or written to disk.
printf '%s\n' "$pem" | gh secret set WORKFLOW_APP_PRIVATE_KEY -R "$repo"
stored=1
pass_ruleset "$slug"
mark done "workflow app ok: '$slug' is installed on $repo only and may write contents and workflows; secret WORKFLOW_APP_PRIVATE_KEY and variables WORKFLOW_APP_CLIENT_ID, WORKFLOW_APP_SLUG stored"
