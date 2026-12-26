#!/bin/bash
set -e

# Shared launcher for Half-Life Dedicated Server (HLDS) games.
# Usage: hlds-start.sh <mod folder> <port> <start map> <max players> [extra hlds args...]
#
# Settings live in <mod>_downloads/bipops.cfg (rendered by configure-game) and run
# through "+servercfgfile bipops.cfg". The engine searches <mod>_downloads after
# <mod>, so that folder also holds custom maps and content; it is the backupdir.
# Passwords stay in the cfg, never on the command line.

MOD="${1:?usage: hlds-start.sh <mod> <port> <map> <maxplayers>}"
PORT="${2:-27015}"
MAP="${3}"
MAXPLAYERS="${4:-16}"
shift 4 || true

cd /game

# shellcheck source=hlds-lib.sh
. /gameservers/_hlds/hlds-lib.sh
PROBLEM=$(hlds_install_problem)
if [ -n "$PROBLEM" ]; then
  echo "ERROR: HLDS ($MOD) install is incomplete ($PROBLEM). Not starting; see the update log above."
  exit 1
fi

# A crash must not dump a core on the Nomad host (core_pattern pipes to systemd-coredump).
ulimit -c 0

# The 32-bit engine loads Steamworks from ~/.steam/sdk32/steamclient.so. The
# steamclient.so in /game fails with "Unable to initialize Steam"; SteamCMD's works.
mkdir -p "$HOME/.steam/sdk32"
ln -sfn /usr/lib/steamcmd/linux32/steamclient.so "$HOME/.steam/sdk32/steamclient.so"

CUSTOM="/game/${MOD}_downloads"
mkdir -p "$CUSTOM/maps"
# Admin-editable settings, executed last by bipops.cfg and kept in backups.
[ -f "$CUSTOM/custom.cfg" ] || printf '// Your own server commands. Runs after the BipOps settings.\n' >"$CUSTOM/custom.cfg"

# sv_logfile 0 still creates an empty log file per map; drop them.
find "/game/$MOD/logs" -maxdepth 1 -name "*.log" -empty -delete 2>/dev/null || true

if ! [[ "$MAXPLAYERS" =~ ^[0-9]+$ ]] || [ "$MAXPLAYERS" -lt 1 ]; then
  MAXPLAYERS=16
elif [ "$MAXPLAYERS" -gt 32 ]; then
  echo "Max players $MAXPLAYERS is above the engine limit; using 32"
  MAXPLAYERS=32
fi

if [ -z "$MAP" ] || { [ ! -f "/game/$MOD/maps/$MAP.bsp" ] && [ ! -f "$CUSTOM/maps/$MAP.bsp" ]; }; then
  FALLBACK=$(head -n1 "$CUSTOM/bipops_mapcycle.txt" 2>/dev/null | tr -d '\r ')
  [ -f "/game/$MOD/maps/$FALLBACK.bsp" ] || [ -f "$CUSTOM/maps/$FALLBACK.bsp" ] ||
    FALLBACK=$(find "/game/$MOD/maps" -maxdepth 1 -name '*.bsp' -printf '%f\n' | sort | head -n1 | sed 's/\.bsp$//')
  echo "Map '$MAP' not found; starting on $FALLBACK"
  MAP="$FALLBACK"
fi

export LD_LIBRARY_PATH="/game:${LD_LIBRARY_PATH}"

echo "Starting HLDS ($MOD): port=$PORT map=$MAP maxplayers=$MAXPLAYERS"
# hlds_linux directly instead of hlds_run: hlds_run relaunches after a crash,
# and the platform must see the exit.
# The engine logs remote console lines with the password ('Rcon: "rcon <challenge>
# <password> <command>"', also for bad attempts); mask the password and any
# password cvar a remote console sets. sed ignores TERM so it drains the last lines.
exec ./hlds_linux -game "$MOD" -strictportbind -port "$PORT" \
  +map "$MAP" -maxplayers "$MAXPLAYERS" +servercfgfile bipops.cfg "$@" \
  > >(trap "" TERM INT; exec sed -u -E -f /gameservers/_hlds/mask-passwords.sed) 2>&1
