#!/bin/bash
# Unit test for bip-restore.sh using a temp tree and stubbed stop command.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*"; exit 1; }

mkdir -p "$T/snaps/hourly.0/sub" "$T/live"
echo old > "$T/snaps/hourly.0/sub/a.txt"
echo keep > "$T/live/extra.txt"
echo cur > "$T/live/sub.txt"
STOPLOG="$T/stop.log"
cat > "$T/stop.sh" <<STUB
#!/bin/sh
test -f $T/maint && echo "stopped \$*" > $STOPLOG
STUB
chmod +x "$T/stop.sh"

export BIPOPS_SNAPSHOT_ROOT="$T/snaps" BIPOPS_SAFETY_ROOT="$T/safety" \
  BIPOPS_MAINTENANCE_FLAG="$T/maint" BIPOPS_RELAUNCH_FLAG="$T/relaunch" BIPOPS_BACKUP_DIRECTORY="$T/live" \
  BIPOPS_STOP_CMD="$T/stop.sh" \
  BIPOPS_SKIP_CHOWN=1 BIPOPS_OWNER="$(id -u):$(id -g)"

BIPOPS_STOP_GRACETIME=12345 "$HERE/bip-restore.sh" hourly.0 >/dev/null
[ -f "$T/live/sub/a.txt" ] || fail "snapshot file not restored"
grep -qx "stopped 12345" "$STOPLOG" || fail "stop command not given BIPOPS_STOP_GRACETIME"
[ ! -e "$T/live/extra.txt" ] || fail "extra file not deleted"
[ -f "$STOPLOG" ] || fail "stop command not run with maintenance flag set"
[ ! -e "$T/maint" ] || fail "maintenance flag not cleared"
[ -e "$T/relaunch" ] || fail "relaunch marker not left for bip-ops.sh"
grep -rq cur "$T"/safety/*/sub.txt || fail "safety snapshot missing"

# backupexcludes: excluded paths survive the restore and stay out of the safety copy.
mkdir -p "$T/live/SpudCache"
echo cache > "$T/live/SpudCache/c.bin"
printf 'backupdir: %s\nbackupexcludes:\n  - SpudCache/\n' "$T/live" > "$T/game.yaml"
BIPOPS_YAML="$T/game.yaml" "$HERE/bip-restore.sh" hourly.0 >/dev/null
[ -f "$T/live/SpudCache/c.bin" ] || fail "excluded path deleted by restore"
[ -f "$T/live/sub/a.txt" ] || fail "snapshot file not restored with excludes"
# shellcheck disable=SC2012
[ ! -e "$(ls -1d "$T"/safety/*/ | sort | tail -1)SpudCache" ] || fail "excluded path copied to safety snapshot"

# rsnapshot layout: --relative puts the full backupdir path inside the snapshot.
mkdir -p "$T/snaps/latest.0/${T#/}/live/rel"
echo rel > "$T/snaps/latest.0/${T#/}/live/rel/r.txt"
"$HERE/bip-restore.sh" latest.0 >/dev/null
[ -f "$T/live/rel/r.txt" ] || fail "relative snapshot not restored from its backupdir subtree"
[ ! -e "$T/live/${T#/}" ] && [ ! -e "$T/live/tmp" ] || fail "relative snapshot nested inside backupdir"

# Stopping the game also stops ofelia, and a backup can run while the game stops
# (rsnapshot rotates latest.0 -> latest.1 and writes the current, possibly broken,
# state as the new latest.0). The restore must use the snapshot as it was when chosen.
echo broken > "$T/live/rel/r.txt"
cat > "$T/stop-rotate.sh" <<STUB
#!/bin/sh
mv "$T/snaps/latest.0" "$T/snaps/latest.1"
mkdir -p "$T/snaps/latest.0/${T#/}"
cp -a "$T/live" "$T/snaps/latest.0/${T#/}/live"
STUB
chmod +x "$T/stop-rotate.sh"
BIPOPS_STOP_CMD="$T/stop-rotate.sh" "$HERE/bip-restore.sh" latest.0 >/dev/null
[ "$(cat "$T/live/rel/r.txt")" = rel ] || fail "restore used a snapshot written while the game stopped"
[ -z "$(ls -Ad "$T"/.restore-staging-* 2>/dev/null)" ] || fail "restore staging left behind"

for bad in "../etc" "hourly" "latest.0; rm" ""; do
  if "$HERE/bip-restore.sh" "$bad" >/dev/null 2>&1; then fail "accepted bad name '$bad'"; fi
done
"$HERE/bip-restore.sh" daily.5 >/dev/null 2>&1 && fail "missing snapshot accepted"
[ ! -e "$T/maint" ] || fail "flag left after failure"
echo "PASS"
