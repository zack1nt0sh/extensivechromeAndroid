#!/usr/bin/env bash
# Write the commits on extensive/<version> back to patches/ and bump the version.
# Patches use 1 line of context (EC_PATCH_CONTEXT) so they survive unrelated
# upstream churn; verify_patches.py + the compile step catch misapplication.
# Usage: scripts/export_patches.sh <version>
source "$(dirname "$0")/common.sh"
VER="${1:?usage: export_patches.sh <version>}"
cd "$SRC_DIR" || exit 1
git rev-parse -q --verify "extensive/$VER" >/dev/null || die "no branch extensive/$VER"

find "$PATCH_DIR" -name '*.patch' -delete
git format-patch -q --zero-commit --no-signature --no-numbered \
  --unified="${EC_PATCH_CONTEXT:-1}" \
  -o "$PATCH_DIR" "refs/tags/$VER..extensive/$VER"
{
  echo "# Applied in order by scripts/apply_patches.sh (git am)."
  echo "# Lines starting with '#' are ignored."
  (cd "$PATCH_DIR" && ls -1 [0-9]*.patch)
} > "$PATCH_DIR/series"
echo "$VER" > "$ROOT_DIR/config/chromium_version"
log "Exported $(grep -cv '^#' "$PATCH_DIR/series") patches for $VER"
