#!/usr/bin/env bash
# Shallow-fetch Chromium <config/chromium_version> for iOS, apply iOS patches,
# run hooks, normalize mtimes (see fetch.sh for why).
source "$(dirname "$0")/../common.sh"

if [[ ! -d "$DEPOT_TOOLS_DIR" ]]; then
  git clone --depth=1 https://chromium.googlesource.com/chromium/tools/depot_tools.git "$DEPOT_TOOLS_DIR"
fi
mkdir -p "$WORK_DIR"
cat > "$WORK_DIR/.gclient" <<GCLIENT
solutions = [{
  "name": "src",
  "url": "https://chromium.googlesource.com/chromium/src.git",
  "managed": False,
  "custom_deps": {},
  "custom_vars": {},
}]
target_os = ["ios"]
GCLIENT

cd "$WORK_DIR" || exit 1
log "gclient sync $CHROMIUM_VERSION for iOS (shallow)"
gclient sync --nohooks --no-history --shallow -D \
  --revision "src@refs/tags/$CHROMIUM_VERSION" -j 16

if [[ -n "$(series_patches)" ]]; then
  "$ROOT_DIR/scripts/apply_patches.sh"
fi

log "gclient runhooks"
gclient runhooks

log "Removing .git directories"
find "$SRC_DIR" -name .git -prune -exec rm -rf {} +

log "Normalizing source mtimes"
find "$SRC_DIR" -path "$SRC_DIR/out" -prune -o -exec touch -h -d '2000-01-01 00:00:00' {} +
du -sh "$SRC_DIR" 2>/dev/null || true
df -h / 2>/dev/null || true
