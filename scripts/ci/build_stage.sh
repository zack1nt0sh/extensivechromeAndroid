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
if [[ ! -f "$OUT_DIR/build.ninja" ]]; then
  log "First stage: gn gen"
  cat "$ROOT_DIR/config/args.gn" "$ROOT_DIR/config/args-ci.gn" > "$OUT_DIR/args.gn"
  [[ -f "$ROOT_DIR/config/args.local.gn" ]] && cat "$ROOT_DIR/config/args.local.gn" >> "$OUT_DIR/args.gn"
  gn gen "$OUT_DIR"
fi

now=$(date +%s)
budget=$(( JOB_START + JOB_MINUTES * 60 - SAVE_MARGIN_MINUTES * 60 - now ))
log "Build budget for this stage: $(( budget / 60 )) min"
(( budget > 600 )) || die "Less than 10 minutes left for building; fetch took too long."

log "Steps left: $(ninja -C "$OUT_DIR" -n "$TARGET" 2>/dev/null | grep -c '^\[' || true)"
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
elif [[ "$timed_out" == true ]] || (( rc == 124 )); then
  log "Time budget used up; next stage will continue"
else
  die "ninja failed (exit $rc) before the time budget ran out"
fi
echo "done=$done" >> "${GITHUB_OUTPUT:-/dev/null}"
du -sh "$OUT_DIR" || true
df -h / /mnt 2>/dev/null || true
