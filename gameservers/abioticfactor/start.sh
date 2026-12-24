#!/bin/bash
set -e

# Abiotic Factor dedicated server (Windows only, Unreal Engine 5, run under distro Wine).
# https://github.com/DFJacob/AbioticFactorDedicatedServer/wiki
# Steam app 2857200 (anonymous SteamCMD, Windows platform).
#   7777/udp  - game port (ABIOTICFACTOR_PORT)
#   27015/udp - Steam query port (ABIOTICFACTOR_QUERY_PORT); A2S answers here
# Both are advertised to Steam, so publish them with the same external and internal numbers.

cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
export SteamAppId=427410
# The server needs no display; keep Wine from looking for one.
unset DISPLAY

PORT="${ABIOTICFACTOR_PORT:-7777}"
QUERY_PORT="${ABIOTICFACTOR_QUERY_PORT:-27015}"
SERVER_NAME="${ABIOTICFACTOR_SERVER_NAME:-BipOps Abiotic Factor Server}"
WORLD_NAME="${ABIOTICFACTOR_WORLD_NAME:-Cascade}"
MAX_PLAYERS="${ABIOTICFACTOR_MAX_PLAYERS:-6}"
SERVER_PASSWORD="${ABIOTICFACTOR_SERVER_PASSWORD:-}"
ADMIN_PASSWORD="${ABIOTICFACTOR_ADMIN_PASSWORD:-}"
PLATFORM_LIMITED="${ABIOTICFACTOR_PLATFORM_LIMITED:-}"

if ! [[ "$MAX_PLAYERS" =~ ^[0-9]+$ ]] || [ "$MAX_PLAYERS" -lt 1 ] || [ "$MAX_PLAYERS" -gt 24 ]; then
  echo "ABIOTICFACTOR_MAX_PLAYERS must be 1-24 (got '$MAX_PLAYERS'), using 6"
  MAX_PLAYERS=6
fi
# The world name is a folder name; keep it to safe characters.
if ! [[ "$WORLD_NAME" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
  echo "ABIOTICFACTOR_WORLD_NAME may only use letters, digits, '-' and '_' (got '$WORLD_NAME'), using Cascade"
  WORLD_NAME=Cascade
fi

SAVED=/game/AbioticFactor/Saved
SERVER_SAVES="$SAVED/SaveGames/Server"
LOG_DIR="$SAVED/Logs"
LOG_FILE="$LOG_DIR/AbioticFactor.log"
BIN=/game/AbioticFactor/Binaries/Win64/AbioticFactorServer-Win64-Shipping.exe

# Admin.ini: add the Steam IDs from ABIOTICFACTOR_ADMIN_STEAMIDS (comma or space
# separated SteamID64s) under [Moderators]. Lines already in the file are kept, so
# admins added in game or by hand survive a restart.
mkdir -p "$SERVER_SAVES"
ADMIN_INI="$SERVER_SAVES/Admin.ini"
ADMIN_IDS="$(echo "${ABIOTICFACTOR_ADMIN_STEAMIDS:-}" | tr ',' ' ')"
if [ -n "${ADMIN_IDS// /}" ]; then
  [ -f "$ADMIN_INI" ] || printf '[Moderators]\n' > "$ADMIN_INI"
  TMP="$(mktemp "$SERVER_SAVES/.Admin.ini.XXXXXX")"
  IDS="$ADMIN_IDS" awk '
    BEGIN {
      n = split(ENVIRON["IDS"], raw, " ")
      for (i = 1; i <= n; i++) if (raw[i] ~ /^[0-9]{17}$/) want[raw[i]] = 1
    }
    function flush(   id) { for (id in want) if (!(id in have)) print "Moderator=" id; flushed = 1 }
    { sub(/\r$/, "") }
    /^\[Moderators\]$/ { insec = 1; seen = 1; print; next }
    /^\[/ { if (insec && !flushed) flush(); insec = 0; print; next }
    insec && /^Moderator=/ { id = $0; sub(/^Moderator=/, "", id); have[id] = 1 }
    { print }
    END { if (!seen) print "[Moderators]"; if (!flushed) flush() }
  ' "$ADMIN_INI" > "$TMP"
  mv -f "$TMP" "$ADMIN_INI"
  for id in $ADMIN_IDS; do
    [[ "$id" =~ ^[0-9]{17}$ ]] || echo "Ignoring ABIOTICFACTOR_ADMIN_STEAMIDS entry '$id' (not a 17-digit SteamID64)"
  done
fi

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

ARGS=(
  -log
  -useperfthreads
  -PORT="$PORT"
  -QUERYPORT="$QUERY_PORT"
  -MaxServerPlayers="$MAX_PLAYERS"
  -SteamServerName="$SERVER_NAME"
  -WorldSaveName="$WORLD_NAME"
)
[ -n "$SERVER_PASSWORD" ] && ARGS+=(-ServerPassword="$SERVER_PASSWORD")
[ -n "$ADMIN_PASSWORD" ] && ARGS+=(-AdminPassword="$ADMIN_PASSWORD")
case "$PLATFORM_LIMITED" in
  "") ;;
  PC|Playstation|Xbox) ARGS+=(-PlatformLimited="$PLATFORM_LIMITED") ;;
  *) echo "ABIOTICFACTOR_PLATFORM_LIMITED must be PC, Playstation or Xbox (got '$PLATFORM_LIMITED'); crossplay stays on" ;;
esac
# shellcheck disable=SC2206
ARGS+=(${ABIOTICFACTOR_EXTRA_ARGS:-})

# UE logs its full command line, passwords included, and the log goes to Loki.
# Follow the -log file (stdout under Wine is block-buffered) through a sed that
# masks them. Start from an empty file; keep only the newest rotated logs.
mkdir -p "$LOG_DIR"
rm -f "$LOG_FILE"
# shellcheck disable=SC2012
ls -t "$LOG_DIR"/AbioticFactor-backup-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f

echo "Starting Abiotic Factor server: port=$PORT query=$QUERY_PORT max_players=$MAX_PLAYERS world=$WORLD_NAME"
wine "$BIN" "${ARGS[@]}" >/dev/null 2>&1 &
SERVER_PID=$!

# Also drop two kinds of noise: the EOS session attribute dump (about 25 lines each
# time the session updates) and the EOS RTC "TickTracker Tick is delayed" warning.
tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null \
  | sed -u -E \
      -e '/EOS_SessionModification_AddAttribute|LogEOSRTC: TickTracker Tick is delayed/d' \
      -e 's/(-(Server|Admin)Password=)("[^"]*"|[^ ]*)/\1***/Ig' &

# The server autosaves the world every 5 minutes ("LogSaveWorld: Display: Finished
# autosaving"). It does not save on SIGTERM or SIGINT under Wine (it exits at once) and
# has no console or RCON to ask for a save, so a stop loses up to 5 minutes of progress.
trap 'kill -TERM "$SERVER_PID" 2>/dev/null || true' TERM INT
status=0
wait "$SERVER_PID" || status=$?
if kill -0 "$SERVER_PID" 2>/dev/null; then wait "$SERVER_PID" || status=$?; fi
sleep 1
exit "$status"
