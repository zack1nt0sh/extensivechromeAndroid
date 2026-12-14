#!/usr/bin/env bash
# Build as much as fits in this job, then stop cleanly so out/ can be cached
# and the next stage continues. Writes done=true|false to $GITHUB_OUTPUT.
#
# Env: JOB_START (epoch secs when the job began), JOB_MINUTES (job timeout),
#      SAVE_MARGIN_MINUTES (time reserved for saving the cache).
source "$(dirname "$0")/../common.sh"
TARGET="${EC_TARGET:-chrome_public_apk}"
JOB_START="${JOB_START:?}"
JOB_MINUTES="${JOB_MINUTES:-355}"
SAVE_MARGIN_MINUTES="${SAVE_MARGIN_MINUTES:-40}"

cd "$SRC_DIR" || exit 1
mkdir -p "$OUT_DIR"

# --- GN args -----------------------------------------------------------------
want_args="$(mktemp)"
# EC_ARGS_FILES: space-separated args files relative to the repo (iOS overrides it).
for a in ${EC_ARGS_FILES:-config/args.gn config/args-ci.gn}; do cat "$ROOT_DIR/$a"; done > "$want_args"
[[ -f "$ROOT_DIR/config/args.local.gn" ]] && cat "$ROOT_DIR/config/args.local.gn" >> "$want_args"
if [[ ! -f "$OUT_DIR/build.ninja" ]]; then
  log "No previous build: gn gen"
  cp "$want_args" "$OUT_DIR/args.gn"
  gn gen "$OUT_DIR"
elif ! cmp -s "$want_args" "$OUT_DIR/args.gn"; then
  log "GN args changed: ninja will re-run gn"
  cp "$want_args" "$OUT_DIR/args.gn"   # newer than build.ninja -> regenerated
fi
rm -f "$want_args"

# --- Incremental rebuild of patched files ---------------------------------------
# fetch.sh gives every source file the same old mtime so a restored out/ is
# considered up to date. Files our patches touch (plus LASTCHANGE, which holds
# the patched commit hash) may differ from the build that produced out/, so
# compare their hashes with the ones recorded at the end of that build and
# give changed files a fresh mtime: ninja then rebuilds just their dependents.
STATE="$OUT_DIR/.ec_tracked_files"
tracked() {
  cat "$PATCH_DIR"/*.patch 2>/dev/null | grep '^diff --git a/' | awk '{print substr($3, 3)}' || true
  echo build/util/LASTCHANGE
  [[ -f "$STATE" ]] && awk '{print $2}' "$STATE"
}
hash_of() { if [[ -f "$SRC_DIR/$1" ]]; then sha256sum "$SRC_DIR/$1" | cut -d' ' -f1; else echo missing; fi; }
mapfile -t TRACKED < <(tracked | sort -u)
changed=0
for f in "${TRACKED[@]}"; do
  old=$(awk -v f="$f" '$2 == f {print $1}' "$STATE" 2>/dev/null || true)
  if [[ "$(hash_of "$f")" != "$old" && -e "$SRC_DIR/$f" ]]; then
    touch "$SRC_DIR/$f"; changed=$((changed + 1)); log "changed since last build: $f"
  fi
done
log "$changed tracked file(s) changed since the build out/ came from"

now=$(date +%s)
budget=$(( JOB_START + JOB_MINUTES * 60 - SAVE_MARGIN_MINUTES * 60 - now ))
log "Build budget for this stage: $(( budget / 60 )) min"
(( budget > 600 )) || die "Less than 10 minutes left for building; fetch took too long."

left=$(ninja -C "$OUT_DIR" -n "$TARGET" 2>/dev/null | grep -o '^\[[0-9]*/[0-9]*\]' | tail -1 | tr -dc '0-9/' | cut -d/ -f2 || true)
log "Steps left: ${left:-0}"
build_start=$(date +%s)
set +e
# SIGINT at the deadline lets ninja stop cleanly; if long-running steps keep it
# busy, SIGKILL follows 5 minutes later (exit 137). Either way the work done so
# far is kept in out/ and .ninja_log, so the next stage resumes from it.
timeout --signal=INT --kill-after=300 "$budget" ninja -C "$OUT_DIR" "$TARGET"
rc=$?
set -e
timed_out=false
(( $(date +%s) - build_start >= budget )) && timed_out=true

done=false
if (( rc == 0 )); then
  done=true
  log "Build complete"
  # Record what this out/ was built from (only now: an interrupted build must
  # re-touch the changed files in the next stage).
  for f in "${TRACKED[@]}"; do echo "$(hash_of "$f") $f"; done > "$STATE"
elif [[ "$timed_out" == true ]] || (( rc == 124 )); then
  log "Time budget used up; next stage will continue"
else
  die "ninja failed (exit $rc) before the time budget ran out"
fi
echo "done=$done" >> "${GITHUB_OUTPUT:-/dev/null}"
du -sh "$OUT_DIR" || true
df -h / /mnt 2>/dev/null || true
