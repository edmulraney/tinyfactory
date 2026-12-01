#!/usr/bin/env bash
# Runs the factory's checks on its own files, in turn, and stops with the status of the first that fails.
# Usage: lint.sh   (from the repo root; `pnpm lint` runs it)
set -euo pipefail

.tinyfactory/scripts/check-inventory.sh
.tinyfactory/scripts/check-decisions.sh
.tinyfactory/scripts/check-free-tier.sh
.tinyfactory/scripts/check-citations.sh
.tinyfactory/scripts/check-rule-files.sh
.tinyfactory/scripts/check-reference-feature.sh
.tinyfactory/scripts/readme.sh > /dev/null
.tinyfactory/scripts/check-action-pins.sh
.tinyfactory/scripts/check-factory.sh
