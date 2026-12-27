#!/bin/bash
# bip-backup: take one "latest" snapshot, never a half-written one.
#
# rsnapshot runs with sync_first (see rsnapshot.conf): "sync" copies backupdir into
# <snapshot_root>/.sync, then "latest" rotates latest.N and hard-links .sync to
# latest.0. A TERM or INT during the sync stops it and skips the rotation, so every
# latest.N stays as it was (the next sync repairs .sync). A TERM during the rotation
# (renames and hard links, seconds at most) waits until the rotation is done.
#
# Run as bipops. Exit 0 on success (rsnapshot warnings included), 1 when cut off,
# 75 when another bip-backup holds the lock, else rsnapshot's exit code.
set -u

CONF="${BIPOPS_RSNAPSHOT_CONF:-/etc/rsnapshot.conf}"
RSNAPSHOT="${BIPOPS_RSNAPSHOT:-/usr/bin/rsnapshot}"
LOCK="${BIPOPS_BACKUP_LOCK:-/tmp/bip-backup.lock}"

log() { echo "[bip-backup] $*"; }

exec 9>>"$LOCK"
if ! flock -n 9; then
  log "another backup is running, skipped"
  exit 75
fi

phase=sync
cut=""
child=""
on_signal() {
  cut=1
  if [ "$phase" = sync ] && [ -n "$child" ]; then
    # setsid made the sync its own process group: stop rsnapshot and its rsync.
    kill -TERM -- "-$child" 2>/dev/null
  fi
}
trap on_signal TERM INT

# run <cmd...>: start the command in its own session and wait for it; a trapped
# signal interrupts wait, so keep waiting until the command has exited.
run() {
  setsid "$@" &
  child=$!
  local rc
  while :; do
    wait "$child"
    rc=$?
    kill -0 "$child" 2>/dev/null || break
  done
  child=""
  return "$rc"
}

phase=sync
run "$RSNAPSHOT" -c "$CONF" sync
rc=$?
sync_pgid=$!
if [ -n "$cut" ]; then
  # rsnapshot exits first; its rsync can need a moment to stop. Keep the lock
  # until it has, so the next backup does not sync into .sync alongside it.
  for _ in $(seq 1 50); do
    kill -0 -- "-$sync_pgid" 2>/dev/null || break
    sleep 0.1
  done
  kill -KILL -- "-$sync_pgid" 2>/dev/null
  log "cut off during the sync: snapshots left as they were"
  exit 1
fi
# rsnapshot exits 2 on warnings (a file vanished while a live game saved).
if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
  log "sync failed (exit $rc): snapshots left as they were"
  exit "$rc"
fi

phase=rotate
run "$RSNAPSHOT" -c "$CONF" latest
rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 2 ]; then
  log "rotation failed (exit $rc)"
  exit "$rc"
fi
exit 0
