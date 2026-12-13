#!/usr/bin/env bash
# Copy the finished APK to dist/ and sign it with the release key if one is
# configured (secrets EC_KEYSTORE_B64 / EC_KEY_ALIAS / EC_KEY_PASS).
# Without a key the APK keeps Chromium's public debug signature.
source "$(dirname "$0")/../common.sh"
mkdir -p "$ROOT_DIR/dist"
APK="$OUT_DIR/apks/ChromePublic.apk"
[[ -f "$APK" ]] || die "APK not found: $APK"
UNSIGNED="$ROOT_DIR/dist/ExtensiveChrome-$CHROMIUM_VERSION-release-unsigned.apk"
FINAL="$ROOT_DIR/dist/ExtensiveChrome-$CHROMIUM_VERSION-arm64.apk"
cp "$APK" "$UNSIGNED"

if [[ -n "${EC_KEYSTORE_B64:-}" && -n "${EC_KEY_ALIAS:-}" ]]; then
  umask 077
  KS="${RUNNER_TEMP:-/tmp}/release.jks"
  base64 -d <<<"$EC_KEYSTORE_B64" > "$KS"
  EC_KEYSTORE="$KS" "$ROOT_DIR/scripts/sign.sh"
  rm -f "$KS" "$UNSIGNED"
  echo "signing=release" >> "${GITHUB_OUTPUT:-/dev/null}"
else
  log "No release key configured: keeping the debug signature"
  mv "$UNSIGNED" "$FINAL"
  sha256sum "$FINAL" | tee "$FINAL.sha256"
  echo "signing=debug" >> "${GITHUB_OUTPUT:-/dev/null}"
fi
echo "apk=$FINAL" >> "${GITHUB_OUTPUT:-/dev/null}"
