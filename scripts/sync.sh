#!/usr/bin/env bash
# Check out the pinned Chromium version (config/chromium_version) and sync deps.
source "$(dirname "$0")/common.sh"
[[ -d "$SRC_DIR/.git" ]] || die "No checkout at $SRC_DIR. Run scripts/bootstrap.sh first."

cd "$SRC_DIR" || exit 1
log "Fetching tag $CHROMIUM_VERSION"
git fetch --depth=1 origin "refs/tags/$CHROMIUM_VERSION:refs/tags/$CHROMIUM_VERSION"

# Throw away any previous patch branch for this version and start clean.
git am --abort 2>/dev/null || true
git checkout -f --detach "refs/tags/$CHROMIUM_VERSION"
git branch -D "$PATCH_BRANCH" 2>/dev/null || true
git clean -fdq -e out/

log "gclient sync (deps for $CHROMIUM_VERSION)"
cd "$WORK_DIR" || exit 1
gclient sync -D --force --reset --with_branch_heads --with_tags --nohooks
gclient runhooks
log "Synced to $CHROMIUM_VERSION"
