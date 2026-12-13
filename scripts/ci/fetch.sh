#!/usr/bin/env bash
# Shallow-fetch Chromium <config/chromium_version> for Android, apply patches,
# run hooks. Used by every build stage (each stage is a fresh runner).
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
  "custom_vars": {"checkout_pgo_profiles": True},
}]
target_os = ["android"]
target_os_only = True
GCLIENT

cd "$WORK_DIR" || exit 1
log "gclient sync $CHROMIUM_VERSION (shallow)"
gclient sync --nohooks --no-history --shallow -D \
  --revision "src@refs/tags/$CHROMIUM_VERSION" -j 16

log "Installing build deps"
sudo "$SRC_DIR/build/install-build-deps.sh" --android --no-prompt --no-chromeos-fonts >/dev/null

"$ROOT_DIR/scripts/apply_patches.sh"

log "gclient runhooks"
gclient runhooks

# Give every source file the same old timestamp. Each stage re-downloads the
# sources (new mtimes), but restores out/ from the previous stage; with all
# inputs older than the restored outputs, ninja only builds what is left.
log "Normalizing source mtimes"
find "$SRC_DIR" -path "$SRC_DIR/out" -prune -o -exec touch -h -d '2000-01-01 00:00:00' {} +
du -sh "$SRC_DIR" 2>/dev/null || true
