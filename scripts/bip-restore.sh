#!/bin/bash
# bip-restore <snapshot-name>
#
# Restore an rsnapshot snapshot over the game's backupdir:
#   1. stop the game (bip-ops.sh holds off restarting while the maintenance flag exists)
#   2. copy current state to a safety snapshot (last 3 kept)
#   3. replace backupdir with the snapshot (files not in the snapshot are deleted)
#   4. fix ownership
#   5. clear the maintenance flag so bip-ops.sh restarts the game
#
# Paths and commands are overridable through env for tests.
set -euo pipefail

SNAP="${1:-}"
SNAPSHOT_ROOT="${BIPOPS_SNAPSHOT_ROOT:-/backups/snapshots}"
SAFETY_ROOT="${BIPOPS_SAFETY_ROOT:-/backups/safety}"
MAINT_FLAG="${BIPOPS_MAINTENANCE_FLAG:-/run/bipops-maintenance}"
RELAUNCH_FLAG="${BIPOPS_RELAUNCH_FLAG:-/run/bipops-relaunch}"
YAML="${BIPOPS_YAML:-/gameservers/${BIPOPS_GAMESERVER:-}/.bip-ops.yaml}"
OWNER="${BIPOPS_OWNER:-bipops:bipops}"
STOP_CMD="${BIPOPS_STOP_CMD:-bip-stop-game}"
SAFETY_KEEP="${BIPOPS_SAFETY_KEEP:-3}"

log() { echo "[restore] $*"; }

if ! [[ "$SNAP" =~ ^(latest|hourly|daily|weekly)\.[0-9]+$ ]]; then
  echo "invalid snapshot name: '$SNAP'" >&2
  exit 2
fi
SRC="$SNAPSHOT_ROOT/$SNAP"
[ -d "$SRC" ] || { echo "snapshot not found: $SRC" >&2; exit 2; }

BACKUPDIR="${BIPOPS_BACKUP_DIRECTORY:-$(yq -r '.backupdir' "$YAML")}"
if [ -z "$BACKUPDIR" ] || [ "$BACKUPDIR" = "null" ] || [ "$BACKUPDIR" = "/" ]; then
  echo "refusing to restore into backupdir '$BACKUPDIR'" >&2
  exit 2
fi

# backupexcludes are not in the snapshot; exclude them here too so the restore
# leaves them in place instead of deleting them (caches, logs).
EXCLUDES=()
if [ -f "$YAML" ]; then
  while IFS= read -r pat; do
    [ -n "$pat" ] && EXCLUDES+=("--exclude=$pat")
  done < <(yq -r '.backupexcludes // [] | .[]' "$YAML")
fi

mkdir -p "$(dirname "$MAINT_FLAG")"
touch "$MAINT_FLAG"

# Stage the snapshot before stopping the game. Stopping also stops ofelia, and a
# backup during the stop (its shutdown backup, or a scheduled one) rotates
# latest.0 -> latest.1 and writes the current state as the new latest.0, so
# restoring "$SRC" after the stop would copy back the state being replaced.
# A hard-link copy is cheap and keeps the old files: rsnapshot never edits a
# snapshot file in place.
STAGE="$(dirname "$SNAPSHOT_ROOT")/.restore-staging-$$"
trap 'rm -f "$MAINT_FLAG"; rm -rf "$STAGE"' EXIT
rm -rf "$STAGE"
cp -al "$SRC" "$STAGE"
SRC="$STAGE"

# bip-ops.sh removes this once it has seen the game stop and relaunched it.
touch "$RELAUNCH_FLAG"

log "stopping game"
# Same wait as a container stop (bip-init sets it from the game's
# S6_KILL_GRACETIME); without it bip-stop-game waits 60 s for processes that
# ignore TERM (Wine games: the game and the noterm wineserver) before killing them.
# shellcheck disable=SC2086
$STOP_CMD ${BIPOPS_STOP_GRACETIME:-}

TS="$(date -u +%Y%m%dT%H%M%SZ)"
SAFETY="$SAFETY_ROOT/$TS"
log "safety snapshot -> $SAFETY"
mkdir -p "$SAFETY"
if [ -d "$BACKUPDIR" ]; then
  rsync -a "${EXCLUDES[@]}" "$BACKUPDIR"/ "$SAFETY"/
fi
# prune old safety snapshots
# shellcheck disable=SC2012
ls -1d "$SAFETY_ROOT"/*/ 2>/dev/null | sort -r | tail -n +"$((SAFETY_KEEP + 1))" | while read -r old; do
  rm -rf "$old"
done

# rsnapshot runs rsync with --relative, so a snapshot holds the full source path
# (latest.0/game/<...>/<backupdir>). Restore from that subtree; copying the
# snapshot root would nest it inside backupdir and delete the live files.
if [ -d "$SRC/${BACKUPDIR#/}" ]; then
  SRC="$SRC/${BACKUPDIR#/}"
fi

log "restoring $SNAP -> $BACKUPDIR"
mkdir -p "$BACKUPDIR"
rsync -a --delete "${EXCLUDES[@]}" "$SRC"/ "$BACKUPDIR"/

log "fixing ownership"
chown -R "$OWNER" "$BACKUPDIR" 2>/dev/null || [ "${BIPOPS_SKIP_CHOWN:-}" = "1" ]

rm -rf "$STAGE"

log "restarting game"
rm -f "$MAINT_FLAG"
trap - EXIT
log "done"
