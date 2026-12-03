#!/usr/bin/env bash
# Checks every tool and login the bootstrap needs, and changes nothing.
# Usage: preflight.sh
#        Exits non-zero having listed the fix for each failure, so a person makes them all in one pass.
set -uo pipefail
. "$(dirname "$0")/present.sh"

fail=0
ok()  { mark done "$1"; }
bad() { mark failed "$1"; echo "  fix: $2"; fail=1; }

# The app's build runs a TypeScript file with node (src/db/migrate.mts), which Node does unaided from 22.18,
# from 23.6 within major 23, and in every later major.
if ! command -v node >/dev/null; then
  bad "node not found" "install Node.js 24"
elif node -e 'const [major, minor] = process.versions.node.split(".").map(Number); process.exit(major >= 24 || (major === 23 && minor >= 6) || (major === 22 && minor >= 18) ? 0 : 1)'; then
  ok "node $(node -v)"
else
  bad "node $(node -v) cannot run the build's migration step" "install Node.js 24"
fi
# scaffold.sh approves esbuild's build with allowBuilds, which pnpm reads from 10.26.
if ! command -v pnpm >/dev/null; then
  bad "pnpm not found" "npm install -g pnpm"
elif [[ "$(pnpm -v)" =~ ^([0-9]+)\.([0-9]+)\. ]] && (( BASH_REMATCH[1] > 10 || (BASH_REMATCH[1] == 10 && BASH_REMATCH[2] >= 26) )); then
  ok "pnpm $(pnpm -v)"
else
  bad "pnpm $(pnpm -v) cannot read the build approvals the scaffold writes: setup works with pnpm 10.26 or newer" "npm install -g pnpm"
fi
command -v git  >/dev/null && ok "git"             || bad "git not found" "install git"
command -v gh   >/dev/null && ok "gh"              || bad "gh not found" "https://cli.github.com"
command -v jq   >/dev/null && ok "jq"              || bad "jq not found" "brew install jq"
# The later steps call these: the purpose interview and the agents' token (claude), the sign-in
# secret (openssl), and the scripts that read what GitHub, Vercel and Neon answer (python3, curl).
command -v claude  >/dev/null && ok "claude"  || bad "claude not found" "install Claude Code: https://claude.com/claude-code"
command -v python3 >/dev/null && ok "python3" || bad "python3 not found" "install Python 3"
command -v openssl >/dev/null && ok "openssl" || bad "openssl not found" "install OpenSSL"
command -v curl    >/dev/null && ok "curl"    || bad "curl not found" "install curl"

if command -v gh >/dev/null; then
  # A gh that lacks a subcommand answers its --help with the parent's help, and exits 0.
  for command in "variable set" "variable list" "project list" "project link"; do
    # Read whole before it is matched: a grep that stops at its first match would end gh with a broken pipe.
    # shellcheck disable=SC2086
    help=$(gh $command --help 2>/dev/null)
    if ! grep -q "^ *gh $command " <<<"$help"; then
      bad "gh is too old for setup: it has no 'gh $command'" \
          "install a current gh from https://cli.github.com (on Debian or Ubuntu, from its apt repository, not the distribution's package)"
      break
    fi
  done
  if owner=$(gh api user --jq .login 2>/dev/null); then
    ok "GitHub login: $owner"
    # Read from GitHub's answer, not from gh auth status (decisions S754).
    if scopes=$(NO_COLOR=1 CLICOLOR_FORCE=0 gh api -i user 2>/dev/null | tr -d ' \r' | awk 'tolower($0) ~ /^x-oauth-scopes:/ { sub(/^[^:]*:/, ""); print; found = 1 } END { exit !found }'); then
      for scope in repo workflow project; do
        case ",$scopes," in
          *",$scope,"*) ok "gh scope: $scope" ;;
          *) bad "gh scope missing: $scope" "gh auth refresh -s $scope" ;;
        esac
      done
    else
      bad "the gh login's scopes could not be read: setup needs a login by gh auth login, or a classic token, with the repo, workflow and project scopes" \
          "gh auth login -s repo,workflow,project (with GH_TOKEN and GITHUB_TOKEN unset)"
    fi
    ssh_user=$(ssh -T git@github.com 2>&1 | sed -n 's/^Hi \([^!]*\)!.*/\1/p')
    [ "$ssh_user" = "$owner" ] && ok "SSH identity: $ssh_user" \
      || bad "SSH identity is '${ssh_user:-none}', gh login is '$owner'" "add an SSH key for $owner, or run: gh auth setup-git"
  else
    bad "gh not logged in" "gh auth login -s repo,workflow,project"
  fi
fi

# A signing key that needs a passphrase makes `git commit` wait forever at a prompt nobody can see.
# commit-tree signs only when told to (-S). With SSH_ASKPASS forced to a program that fails,
# ssh-keygen fails at once where it would have asked for the passphrase.
if command -v git >/dev/null && [ "$(git config --get commit.gpgsign)" = "true" ]; then
  probe=$(git rev-parse --git-dir >/dev/null 2>&1 && pwd || { d=$(mktemp -d); git init -q "$d"; echo "$d"; })
  tree=$(git -C "$probe" hash-object -t tree -w --stdin </dev/null)
  if SSH_ASKPASS=/usr/bin/false SSH_ASKPASS_REQUIRE=force perl -e 'alarm 10; exec @ARGV' \
    git -C "$probe" commit-tree -S "$tree" -m "signing probe" </dev/null >/dev/null 2>&1; then
    ok "commit signing works without a prompt"
  else
    bad "commit signing needs a passphrase or fails (key: $(git config --get user.signingkey))" \
        "sign with a key ssh-agent holds (ssh-add -l lists them): git config --global user.signingkey <its .pub file>, or: git config --global commit.gpgsign false"
  fi
fi

if vercel_user=$(npx --yes vercel@latest whoami 2>/dev/null | tail -1) && [ -n "$vercel_user" ]; then
  ok "Vercel login: $vercel_user"
else
  bad "Vercel not logged in" "npx vercel@latest login"
fi

[ "$fail" -eq 0 ] && mark done "preflight passed" || mark failed "preflight failed"
exit "$fail"
