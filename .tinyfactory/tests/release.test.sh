#!/usr/bin/env bash
# Tests for .tinyfactory/scripts/release.sh: nothing changes before a "y", and a "y" releases and publishes in order.
. "$(dirname "$0")/helpers.sh"

notes='## Build
- A build that stopped can be started again from where it stopped.'

# a_clone: a clone on main whose origin holds v0.1.0 and one commit after it. The stub for claude reads all of its stdin,
# as claude does when it is piped, then prints $T/notes. npm's
# `version` is the machine's own. At `gh release create`, $T/order notes whether origin holds v1.2.0 with that version
# in its package.json, and $T/body holds the notes given; at `npm publish`, $T/order notes it. A command that is in
# $T/failing fails.
a_clone() {
  git init -q -b main .
  printf '{\n  "name": "tinyfactory",\n  "version": "0.1.0"\n}\n' > package.json
  git add package.json && git commit -q -m "feat: Set up a board"
  git tag v0.1.0
  git commit -q --allow-empty -m "feat: Resume a stopped build"
  git init -q --bare "$T/origin"
  git remote add origin "$T/origin"
  git push -q origin main v0.1.0
  start=$(git rev-parse HEAD)
  printf '%s\n' "$notes" > "$T/notes"
  : > "$T/order"
  : > "$T/failing"
  stub claude 'cat > /dev/null; cat "$T/notes"'
  real node npm
  mv "$T/bin/npm" "$T/npm"
  stub npm '
    ! grep -qxF "npm $1" "$T/failing" || exit 1
    case "$1" in
      version) exec "$T/npm" "$@" ;;
      publish) echo "publish $(jq -r .version package.json)" >> "$T/order" ;;
      *) exit 97 ;;
    esac'
  stub gh '
    ! grep -qxF "gh $1 $2" "$T/failing" || exit 1
    [ "$1 $2" = "release create" ] || exit 97
    if [ "$(git --git-dir="$T/origin" show v1.2.0:package.json 2>/dev/null | jq -r .version)" = 1.2.0 ]; then
      echo "release of v1.2.0, pushed" >> "$T/order"
    else
      echo "release of v1.2.0, not pushed" >> "$T/order"
    fi
    while [ $# -gt 0 ]; do [ "$1" != --notes ] || printf "%s\n" "$2" > "$T/body"; shift; done'
}
# expect_unchanged: no commit, tag, push, release or publish happened.
expect_unchanged() {
  [ "$(git rev-parse HEAD)" = "$start" ] || fail "expected no new commit"
  [ -z "$(git tag -l v1.2.0)" ] || fail "expected no tag v1.2.0"
  [ "$(git --git-dir="$T/origin" rev-parse main)" = "$start" ] || fail "expected origin's main unchanged"
  [ "$(jq -r .version package.json)" = 0.1.0 ] || fail "expected package.json to keep version 0.1.0"
  expect_no_call "gh "
  expect_no_call "npm "
}

scenario "on y, sets the version, commits and tags it, pushes both, creates the release with the drafted notes, then publishes"
a_clone
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_status 0
expect_output "$notes"
expect_calls 1 "claude "
[ "$(cat "$T/order")" = "release of v1.2.0, pushed"$'\n'"publish 1.2.0" ] \
  || fail "expected the release to be created after the push, and the package published after it, got: $(cat "$T/order")"
[ "$(cat "$T/body")" = "$notes" ] || fail "expected the release's body to be the drafted notes, got: $(cat "$T/body")"
[ "$(git rev-parse HEAD~1)" = "$start" ] || fail "expected one new commit"
[ "$(git show HEAD:package.json | jq -r .version)" = 1.2.0 ] || fail "expected the new commit to set version 1.2.0"
[ "$(git rev-parse 'v1.2.0^{commit}')" = "$(git rev-parse HEAD)" ] || fail "expected v1.2.0 to tag the new commit"
[ "$(git --git-dir="$T/origin" rev-parse main)" = "$(git rev-parse HEAD)" ] || fail "expected origin's main to be the new commit"
[ -z "$(git status --porcelain)" ] || fail "expected a clean tree"

for answer in n Y yes ""; do
  scenario "on the answer '$answer', changes nothing and calls neither gh nor npm"
  a_clone
  run "$scripts/release.sh" 1.2.0 <<<"$answer"
  expect_status 0
  expect_output "$notes"
  expect_output "Nothing was released."
  expect_unchanged
done

scenario "with no answer to read, changes nothing"
a_clone
run "$scripts/release.sh" 1.2.0 </dev/null
expect_status 0
expect_output "Nothing was released."
expect_unchanged

for version in 1.2 v1.2.0 1.2.0-beta.1 ""; do
  scenario "stops before drafting notes when the version is '$version'"
  a_clone
  run "$scripts/release.sh" "$version" <<<"y"
  expect_failure
  expect_output "Usage: release.sh <version>"
  expect_no_call "claude"
  expect_unchanged
done

scenario "stops before drafting notes when a tracked file is changed"
a_clone
echo "draft" >> README.md && git add README.md && git commit -q -m "docs: Add a readme" && start=$(git rev-parse HEAD)
git push -q origin main
echo "more" >> README.md
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "The working tree holds changes, which npm publish would pack"
expect_no_call "claude"
expect_unchanged

scenario "stops before drafting notes when an untracked file is present"
a_clone
echo "secret" > notes.txt
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "The working tree holds changes, which npm publish would pack"
expect_output "notes.txt"
expect_no_call "claude"
expect_unchanged

scenario "stops before drafting notes on a branch other than main"
a_clone
git checkout -q -b feat/9-resume-builds
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "A release is made from main, and feat/9-resume-builds is checked out."
expect_no_call "claude"
expect_unchanged

scenario "stops before asking when the notes cannot be drafted"
a_clone
stub claude 'exit 1'
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "The release notes could not be drafted, so nothing was asked or released."
expect_no_output "Release tinyfactory"
expect_unchanged

scenario "stops when npm cannot set the version, and pushes, releases and publishes nothing"
a_clone
echo "npm version" > "$T/failing"
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "npm version could not set version 1.2.0, commit it and tag it v1.2.0, so nothing was pushed, released or published."
[ "$(git --git-dir="$T/origin" rev-parse main)" = "$start" ] || fail "expected origin's main unchanged"
expect_no_call "gh "
expect_no_call "npm publish"

scenario "stops when the push fails, and releases and publishes nothing"
a_clone
git remote set-url origin "$T/nowhere"
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "v1.2.0 is committed and tagged here, but git push failed, so nothing was released or published."
expect_no_call "gh "
expect_no_call "npm publish"

scenario "stops when the release cannot be created, and publishes nothing"
a_clone
echo "gh release create" > "$T/failing"
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "main and v1.2.0 are on GitHub, but its release could not be created, so nothing was published to npm."
expect_no_call "npm publish"

scenario "stops when npm publish fails, and says the release is on GitHub"
a_clone
echo "npm publish" > "$T/failing"
run "$scripts/release.sh" 1.2.0 <<<"y"
expect_failure
expect_output "The release v1.2.0 is on GitHub, but npm publish failed, so npm does not have version 1.2.0."
