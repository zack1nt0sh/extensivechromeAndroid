#!/usr/bin/env bash
# Rebase our patch commits onto a NEW Chromium version and regenerate patches/.
# Usage: scripts/refresh_patches.sh <new_version>
# Workflow: see docs/UPDATING.md.
source "$(dirname "$0")/common.sh"
NEW="${1:?usage: refresh_patches.sh <new_version>}"
OLD_BRANCH="$PATCH_BRANCH"
NEW_BRANCH="extensive/$NEW"
cd "$SRC_DIR" || exit 1

git rev-parse -q --verify "$OLD_BRANCH" >/dev/null \
  || die "$OLD_BRANCH missing: run scripts/sync.sh && scripts/apply_patches.sh first"
git fetch --depth=1 origin "refs/tags/$NEW:refs/tags/$NEW"

log "Rebasing $OLD_BRANCH onto $NEW"
git checkout -q -B "$NEW_BRANCH" "$OLD_BRANCH"
if ! git rebase --onto "refs/tags/$NEW" "refs/tags/$CHROMIUM_VERSION"; then
  cat >&2 <<MSG
Conflicts. Resolve them, then 'git rebase --continue', then re-run:
  scripts/export_patches.sh $NEW
MSG
  exit 1
fi
"$(dirname "$0")/export_patches.sh" "$NEW"
