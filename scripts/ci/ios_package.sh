#!/usr/bin/env bash
# Zip the simulator app bundle for download.
source "$(dirname "$0")/../common.sh"
APP="$OUT_DIR/content_shell.app"
[[ -d "$APP" ]] || die "App bundle not found: $APP"
mkdir -p "$ROOT_DIR/dist"
ZIP="$ROOT_DIR/dist/ExtensiveChrome-iPadSimulator-$CHROMIUM_VERSION.zip"
(cd "$OUT_DIR" && ditto -c -k --sequesterRsrc --keepParent content_shell.app "$ZIP")
sha256sum "$ZIP" | tee "$ZIP.sha256"
du -sh "$APP" "$ZIP"
