#!/usr/bin/env bash
# Tests that no workflow's checkout fetches every branch: `sessions`, which grows with every run, among them (#808).
. "$(dirname "$0")/helpers.sh"

scenario "no workflow checks out with fetch-depth: 0, which fetches every branch; a job fetches the history it needs by name"
found=$(grep -n -E '^[[:space:]]*fetch-depth:[[:space:]]*0([[:space:]]|$)' "$root"/.tinyfactory/workflows/*.yml | sed "s|^$root/||" || true)
[ -z "$found" ] || fail "expected each checkout to fetch one commit and a job to fetch more by name, as git fetch --unshallow origin <ref> does, got:
$found"
[ "$(grep -c -E '^[[:space:]]*-[[:space:]]+uses:[[:space:]]*actions/checkout@' "$root"/.tinyfactory/workflows/ci.yml)" -gt 0 ] \
  || fail "expected ci.yml to check out the repository, so that this test reads the workflows"
