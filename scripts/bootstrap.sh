#!/usr/bin/env bash
# One-time setup: depot_tools + a Chromium Android checkout.
# Needs ~150 GB free disk, 32 GB+ RAM recommended, Ubuntu 22.04/24.04 x86_64.
source "$(dirname "$0")/common.sh"

if [[ ! -d "$DEPOT_TOOLS_DIR" ]]; then
  log "Cloning depot_tools"
  git clone https://chromium.googlesource.com/chromium/tools/depot_tools.git "$DEPOT_TOOLS_DIR"
fi

mkdir -p "$WORK_DIR"
cd "$WORK_DIR" || exit 1
if [[ ! -d src/.git ]]; then
  log "Fetching Chromium for Android (this takes hours)"
  # --no-history keeps the checkout small; tags are fetched on demand by sync.sh.
  fetch --nohooks --no-history android
fi

log "Installing build dependencies (sudo)"
"$SRC_DIR/build/install-build-deps.sh" --android --no-prompt

log "Done. Next: scripts/sync.sh && scripts/apply_patches.sh && scripts/build.sh"
