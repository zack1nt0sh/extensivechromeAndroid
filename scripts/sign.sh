#!/usr/bin/env bash
# Sign the release APK with your own key (never commit the keystore).
# Usage: EC_KEYSTORE=keystore/release.jks EC_KEY_ALIAS=release scripts/sign.sh
source "$(dirname "$0")/common.sh"
: "${EC_KEYSTORE:?set EC_KEYSTORE}"; : "${EC_KEY_ALIAS:?set EC_KEY_ALIAS}"
IN="$ROOT_DIR/dist/ExtensiveChrome-$CHROMIUM_VERSION-release-unsigned.apk"
OUT="$ROOT_DIR/dist/ExtensiveChrome-$CHROMIUM_VERSION-arm64.apk"
APKSIGNER="$(find "$SRC_DIR"/third_party/android_sdk/public/build-tools -name apksigner -type f | sort -V | tail -1)"
ZIPALIGN="$(dirname "$APKSIGNER")/zipalign"
"$ZIPALIGN" -p -f 4 "$IN" "$OUT.tmp"
# Key password is read from EC_KEY_PASS / prompted; never put it on the command line.
"$APKSIGNER" sign --ks "$EC_KEYSTORE" --ks-key-alias "$EC_KEY_ALIAS" \
  ${EC_KEY_PASS:+--ks-pass env:EC_KEY_PASS} --out "$OUT" "$OUT.tmp"
rm -f "$OUT.tmp"
"$APKSIGNER" verify --print-certs "$OUT"
sha256sum "$OUT" | tee "$OUT.sha256"
