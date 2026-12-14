#!/usr/bin/env bash
# Shared settings for all scripts. Source, don't execute.
# shellcheck disable=SC2034  # variables are used by the sourcing scripts
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${EC_WORK_DIR:-$ROOT_DIR/chromium}"     # gclient root (contains src/)
SRC_DIR="$WORK_DIR/src"
DEPOT_TOOLS_DIR="${EC_DEPOT_TOOLS:-$ROOT_DIR/depot_tools}"
OUT_NAME="${EC_OUT:-Release}"
OUT_DIR="$SRC_DIR/out/$OUT_NAME"
PATCH_DIR="${EC_PATCH_DIR:-$ROOT_DIR/patches}"
CHROMIUM_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/config/chromium_version")"
PATCH_BRANCH="extensive/$CHROMIUM_VERSION"

export PATH="$DEPOT_TOOLS_DIR:$PATH"
export DEPOT_TOOLS_UPDATE="${DEPOT_TOOLS_UPDATE:-1}"

log() { printf '\033[1;34m[extensive]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[extensive] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Patches in series order (skips comments and blank lines).
series_patches() {
  grep -v -E '^\s*(#|$)' "$PATCH_DIR/series"
}
