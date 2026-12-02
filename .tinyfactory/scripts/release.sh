#!/usr/bin/env bash
# Releases a version of tinyfactory: prints its notes, and on the owner's y tags, releases and publishes it.
# Usage: release.sh <version>   (`pnpm release <version>`, from the repo root of a clone on main, with gh and npm signed in)
#        <version> is x.y.z. On y it sets the version in package.json, commits it, tags it v<version>, pushes both,
#        creates the GitHub release with the notes as its body and runs npm publish. Any other answer changes nothing.
set -euo pipefail

die() { echo "$1" >&2; exit 1; }

version="${1:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || die "Usage: release.sh <version>, such as 1.2.0: three numbers, with no v."
tag="v$version"

# Every check comes before the question, as what follows a y cannot be undone (decisions D937a).
changes=$(git status --porcelain) \
  || die "release.sh must be run in a clone of the repository: git could not read the working tree."
# npm publish packs every file in the folder, an untracked one too (.npmignore).
[ -z "$changes" ] || die "The working tree holds changes, which npm publish would pack. Commit or remove them first:"$'\n'"$changes"
branch=$(git symbolic-ref --quiet --short HEAD) || branch="no branch"
[ "$branch" = main ] || die "A release is made from main, and $branch is checked out."

# Drafted once, so the release holds the notes the owner read.
notes=$("$(dirname "$0")/release-notes.sh") || die "The release notes could not be drafted, so nothing was asked or released."
printf '%s\n\n' "$notes"
printf 'Release tinyfactory %s with these notes, and publish it to npm? Only y does: ' "$tag"
answer=""
read -r answer || true
if [ "$answer" != y ]; then
  echo "Nothing was released."
  exit 0
fi

npm version "$version" --message "chore: Release v%s" \
  || die "npm version could not set version $version, commit it and tag it $tag, so nothing was pushed, released or published."
# Atomic, so GitHub never holds the tag without its commit on main.
git push --atomic origin main "$tag" \
  || die "$tag is committed and tagged here, but git push failed, so nothing was released or published."
# Without --verify-tag, gh would make a missing tag itself, from what main holds on GitHub.
gh release create "$tag" --notes "$notes" --verify-tag \
  || die "main and $tag are on GitHub, but its release could not be created, so nothing was published to npm."
npm publish || die "The release $tag is on GitHub, but npm publish failed, so npm does not have version $version."
echo "Released $tag on GitHub, and published version $version to npm."
