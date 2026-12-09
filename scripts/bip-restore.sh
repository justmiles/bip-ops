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

mkdir -p "$(dirname "$MAINT_FLAG")"
touch "$MAINT_FLAG"
trap 'rm -f "$MAINT_FLAG"' EXIT

log "stopping game"
$STOP_CMD

TS="$(date -u +%Y%m%dT%H%M%SZ)"
SAFETY="$SAFETY_ROOT/$TS"
log "safety snapshot -> $SAFETY"
mkdir -p "$SAFETY"
if [ -d "$BACKUPDIR" ]; then
  rsync -a "$BACKUPDIR"/ "$SAFETY"/
fi
# prune old safety snapshots
# shellcheck disable=SC2012
ls -1d "$SAFETY_ROOT"/*/ 2>/dev/null | sort -r | tail -n +"$((SAFETY_KEEP + 1))" | while read -r old; do
  rm -rf "$old"
done

log "restoring $SNAP -> $BACKUPDIR"
mkdir -p "$BACKUPDIR"
rsync -a --delete "$SRC"/ "$BACKUPDIR"/

log "fixing ownership"
chown -R "$OWNER" "$BACKUPDIR" 2>/dev/null || [ "${BIPOPS_SKIP_CHOWN:-}" = "1" ]

log "restarting game"
rm -f "$MAINT_FLAG"
trap - EXIT
log "done"
