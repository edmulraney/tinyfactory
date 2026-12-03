#!/usr/bin/env bash
# Tests for bootstrap's preflight.sh: the gh login's scopes, a gh too old for setup, and pnpm's version.
. "$(dirname "$0")/helpers.sh"

preflight="$root/.claude/skills/bootstrap/scripts/preflight.sh"

# a_machine <scopes header>: every tool and login preflight checks is there. GitHub answers `gh api -i user` with the
# header line given, ended by CRLF as GitHub sends it, or with none when it is empty. `gh auth status` prints what
# $T/auth-status holds, and without it fails as a gh with no --active flag does. A file $T/no-variable makes a gh with
# no `gh variable`; $T/no-project-link one with `gh project` but no `gh project link`. pnpm is 10.32.1, or the version
# $T/pnpm-version holds.
a_machine() {
  { printf 'HTTP/2.0 200 OK\r\n'; [ -z "$1" ] || printf '%s\r\n' "$1"; printf '\r\n{"login":"owner"}\n'; } > "$T/response"
  stub gh '
    case "$*" in
      "variable "*" --help")
        if [ -e "$T/no-variable" ]; then echo "unknown command \"variable\" for \"gh\"" >&2; exit 1; fi
        printf "USAGE\n  gh %s [flags]\n" "${*% --help}" ;;
      "project link --help")
        if [ -e "$T/no-project-link" ]; then printf "USAGE\n  gh project <command> [flags]\n"; exit 0; fi
        printf "USAGE\n  gh project link [<number>] [flags]\n" ;;
      "project list --help") printf "USAGE\n  gh project list [flags]\n" ;;
      "api user --jq .login") json "{\"login\":\"owner\"}" "$@" ;;
      "api -i user") cat "$T/response" ;;
      "auth status"*)
        if [ -e "$T/auth-status" ]; then cat "$T/auth-status"; else echo "unknown flag: --active" >&2; exit 1; fi ;;
      *) echo "unexpected call: gh $*" >&2; exit 1 ;;
    esac'
  stub node '[ "$1" != -v ] || echo v24.0.0'
  stub pnpm '[ "$1" = -v ] && { cat "$T/pnpm-version" 2>/dev/null || echo 10.32.1; }'
  stub claude 'exit 0'
  stub openssl 'exit 0'
  stub ssh 'echo "Hi owner! You have successfully authenticated, but GitHub does not provide shell access." >&2; exit 1'
  stub npx 'echo owner'
}

scenario "finds the scopes granted in GitHub's header, whatever its letter case, ended by CRLF"
a_machine 'X-Oauth-Scopes: gist, project, read:org, repo, workflow'
echo '  - Token scopes: gist, project, read:org, repo, workflow' > "$T/auth-status"
run "$preflight"
expect_status 0
expect_output "✓ gh scope: repo"
expect_output "✓ gh scope: workflow"
expect_output "✓ gh scope: project"
expect_output "✓ preflight passed"

scenario "does not take public_repo for repo"
a_machine 'x-oauth-scopes: public_repo, workflow, project'
run "$preflight"
expect_status 1
expect_output "✗ gh scope missing: repo"
expect_output "fix: gh auth refresh -s repo"
expect_output "✓ gh scope: workflow"
expect_output "✓ gh scope: project"

scenario "names a missing scope and its fix"
a_machine 'X-OAuth-Scopes: repo, workflow'
run "$preflight"
expect_status 1
expect_output "✓ gh scope: repo"
expect_output "✓ gh scope: workflow"
expect_output "✗ gh scope missing: project"
expect_output "fix: gh auth refresh -s project"

scenario "says in one line that the scopes could not be read when GitHub sends no header, as for a fine-grained token"
a_machine ''
run "$preflight"
expect_status 1
expect_output "✗ the gh login's scopes could not be read"
expect_output "fix: gh auth login -s repo,workflow,project"
expect_no_output "gh scope missing"

scenario "goes by GitHub's header where gh auth status says every scope is granted"
a_machine 'X-OAuth-Scopes: repo, workflow'
echo "  - Token scopes: 'repo', 'workflow', 'project'" > "$T/auth-status"
run "$preflight"
expect_status 1
expect_output "✗ gh scope missing: project"

scenario "asks for a current gh when it has no gh variable"
a_machine 'X-OAuth-Scopes: project, repo, workflow'
touch "$T/no-variable"
run "$preflight"
expect_status 1
expect_output "✗ gh is too old for setup: it has no 'gh variable set'"
expect_output "fix: install a current gh from https://cli.github.com"
expect_output "✓ gh scope: repo"

scenario "asks for a current gh when it has gh project but no gh project link, whose help is then gh project's"
a_machine 'X-OAuth-Scopes: project, repo, workflow'
touch "$T/no-project-link"
run "$preflight"
expect_status 1
expect_output "✗ gh is too old for setup: it has no 'gh project link'"

for version in 10.26.0 10.32.1 12.25.1; do
  scenario "passes pnpm $version, which reads the allowBuilds the scaffold writes"
  a_machine 'X-OAuth-Scopes: project, repo, workflow'
  echo "$version" > "$T/pnpm-version"
  run "$preflight"
  expect_status 0
  expect_output "✓ pnpm $version"
done

for version in 10.25.1 9.15.9; do
  scenario "stops on pnpm $version, which reads no allowBuilds, and names the versions setup works with"
  a_machine 'X-OAuth-Scopes: project, repo, workflow'
  echo "$version" > "$T/pnpm-version"
  run "$preflight"
  expect_status 1
  expect_output "✗ pnpm $version cannot read the build approvals the scaffold writes: setup works with pnpm 10.26 or newer"
  expect_output "fix: npm install -g pnpm"
done
