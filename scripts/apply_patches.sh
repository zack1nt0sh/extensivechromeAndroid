#!/usr/bin/env bash
# Apply patches/series on top of the pinned tag as real git commits on
# branch extensive/<version>. Commits make rebasing to a new version trivial
# (see scripts/refresh_patches.sh).
source "$(dirname "$0")/common.sh"
cd "$SRC_DIR" || exit 1

# Base = the version tag; in shallow CI checkouts (gclient --no-history) the
# tag ref may not exist locally, but HEAD is already that commit.
BASE="$(git rev-parse -q --verify "refs/tags/$CHROMIUM_VERSION^{commit}" || git rev-parse HEAD)"
git checkout -q -B "$PATCH_BRANCH" "$BASE"
while read -r p; do
  log "Applying $p"
  if ! git -c user.name=ExtensiveChrome -c user.email=noreply@example.invalid \
        am --3way --keep-cr --committer-date-is-author-date "$PATCH_DIR/$p"; then
    git am --abort || true
    die "$p does not apply to $CHROMIUM_VERSION. Fix it with scripts/refresh_patches.sh (see docs/UPDATING.md)."
  fi
done < <(series_patches)
log "All patches applied on $PATCH_BRANCH"
