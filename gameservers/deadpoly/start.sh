#!/bin/bash
set -e

# DeadPoly dedicated server (Windows only, UE 5.6, run headless under distro
# Wine). Steam app 2208380 (anonymous SteamCMD, Windows platform); the game is
# app 1621070.
#   7777/udp - game port (DEADPOLY_PORT, "-Port="). The only socket the
#              server opens to players.
# The server lists itself with Epic Online Services (Redpoint EOS, the
# developer's EOS client ships inside the game; no Steam, no query port, no
# A2S, no RCON) under the public address EOS sees and its own port number, so
# the platform publishes the port with the same number inside and outside.
#
# Settings: DeadPoly/Saved/Config/WindowsServer/Game.ini, section
# [/Game/DeadPoly/BP_Game.BP_Game_C], rewritten from the environment at every
# start (see README for what each key does and what was checked).

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=1621070
# Headless: the server needs no display, and no console either (a console
# Ctrl+C does not save; see Stop).
unset DISPLAY

GAME_EXE=DeadPolyServer.exe
GAME_BIN=/game/DeadPoly/Binaries/Win64/$GAME_EXE
SAVED=/game/DeadPoly/Saved
SAVE_DIR="$SAVED/SaveGames"
CONFIG_DIR="$SAVED/Config/WindowsServer"
TEMPLATE_DIR="$SAVED/1 RENAME Config/WindowsServer"
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/DeadPoly.log"
STATE=/tmp/deadpoly-save-state

# The install has a 195 KB launcher next to a 330 MB shipping exe; a cut
# download leaves the big one short or missing.
if [ ! -f "$GAME_BIN" ] || [ "$(stat -c %s "$GAME_BIN")" -lt 100000000 ]; then
  echo "ERROR: $GAME_BIN is missing or incomplete; the install did not complete" >&2
  exit 1
fi

# --- settings ---------------------------------------------------------------

int_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a whole number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$((10#$value))"
}

PORT="$(int_setting DEADPOLY_PORT 7777 1024 65535)"
# The vendor's Game.ini: "PlayerSlots=20 ; Max is 50". The platform passes 0
# for "the size's maximum".
[ "${DEADPOLY_MAX_PLAYERS:-}" = 0 ] && DEADPOLY_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting DEADPOLY_MAX_PLAYERS 20 1 50)"

# Mode: the vendor's Game.ini says "0=PvP 1=PvE 2=NoRaid".
case "$(printf '%s' "${DEADPOLY_MODE:-PvP}" | tr '[:upper:]' '[:lower:]' | tr -d ' _-')" in
  pvp|0) MODE=0 MODE_NAME=PvP ;;
  pve|1) MODE=1 MODE_NAME=PvE ;;
  noraid|pvpnoraid|2) MODE=2 MODE_NAME=NoRaid ;;
  *) echo "WARNING: DEADPOLY_MODE='${DEADPOLY_MODE}' is not PvP, PvE or NoRaid; using PvP" >&2; MODE=0 MODE_NAME=PvP ;;
esac

# Server name: letters, digits, spaces, '-' and '_' (the vendor: special
# characters usually hide the server from the browser), up to 50 characters.
# Anything else, control characters included, becomes a space, so a name can
# never start a new line (another key) in Game.ini.
DEFAULT_NAME="BipOps DeadPoly"
SERVER_NAME="$(printf '%s' "${DEADPOLY_SERVER_NAME:-$DEFAULT_NAME}" | tr -c 'A-Za-z0-9 _-' ' ' | tr -s ' ' | cut -c1-50 | sed 's/^ //; s/ *$//')"
[ -z "$SERVER_NAME" ] && SERVER_NAME="$DEFAULT_NAME"
if [ -n "${DEADPOLY_SERVER_NAME:-}" ] && [ "$SERVER_NAME" != "$DEADPOLY_SERVER_NAME" ]; then
  echo "WARNING: DEADPOLY_SERVER_NAME uses characters other than letters, digits, spaces, '-' and '_' (or is over 50 characters); using '$SERVER_NAME'" >&2
fi

# Admins: the in-game IDs players find in their Trust menu (top left of the
# inventory), comma or space separated. Nobody is admin unless listed.
ADMIN_LINES=""
ADMIN_COUNT=0
for id in $(printf '%s' "${DEADPOLY_ADMIN_IDS:-}" | tr ',;' '  '); do
  if [[ "$id" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
    ADMIN_LINES+="Admins=\"$id\""$'\r\n'
    ADMIN_COUNT=$((ADMIN_COUNT + 1))
  else
    echo "WARNING: ignoring admin ID '$(printf '%s' "$id" | tr -dc 'A-Za-z0-9_-' | cut -c1-64)...': IDs are letters and digits only" >&2
  fi
done

mkdir -p "$CONFIG_DIR" "$SAVE_DIR" "$LOG_DIR"
# Engine.ini: the vendor's template (content paths and the save slot name
# "Server"), copied fresh at every start.
if [ -f "$TEMPLATE_DIR/Engine.ini" ]; then
  cp -f "$TEMPLATE_DIR/Engine.ini" "$CONFIG_DIR/Engine.ini"
fi
# Game.ini (CRLF, as the vendor ships it). Private=False: a private server is
# hidden from the browser and kicks anyone not on an allow list of in-game
# IDs; that could not be checked without a game client, so it is not
# offered. TravelOff=True: a standalone server, where characters and gear
# cannot be brought in from (or taken out to) other servers; the vendor says
# a world keeps the value it was created with.
tmp="$(mktemp "$CONFIG_DIR/.game.XXXXXX")"
printf '[/Game/DeadPoly/BP_Game.BP_Game_C]\r\nServerName=%s\r\nPlayerSlots=%s\r\nMode=%s\r\nPrivate=False\r\nTravelOff=True\r\n%s' \
  "$SERVER_NAME" "$MAX_PLAYERS" "$MODE" "$ADMIN_LINES" >"$tmp"
chmod 644 "$tmp"
mv -f "$tmp" "$CONFIG_DIR/Game.ini"

# --- Wine -------------------------------------------------------------------

if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm
# shim so a stop never cuts a save in half (see Stop); cleanup kills it.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

# UE renames the last log to DeadPoly-backup-<time>.log at each start; keep five.
ls -1t "$LOG_DIR"/DeadPoly-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
# Each start also leaves a Saved/Config/CrashReportClient/UECC-* folder; keep three.
ls -1dt "$SAVED"/Config/CrashReportClient/UECC-* 2>/dev/null | tail -n +4 | while read -r old; do rm -rf "$old"; done
touch "$LOG_DIR/.launch"
echo idle >"$STATE"

world_state="new world"
[ -f "$SAVE_DIR/Server/Level.sav" ] && world_state="saved world (SaveGames/Server)"
echo "Starting DeadPoly: name '$SERVER_NAME', $world_state, port $PORT/udp, mode $MODE_NAME, max players $MAX_PLAYERS, admins $ADMIN_COUNT, travel off (standalone server)"

# --- stop -------------------------------------------------------------------

# Stop: DeadPoly does not save on exit. A console Ctrl+C (with or without a
# console) and SIGTERM end the server at once with no shutdown lines, and the
# vendor's own notes say closing the server risks "up to a 5 minute
# rollback": the world is saved by the autosave only. A stop keeps what the
# last autosave wrote. The hook only makes sure a stop never lands in the
# middle of a save: if one is running it waits for it (a few seconds), then
# ends the server.
game_pid() { pgrep -u "$(id -u)" -f '^Z:.game.DeadPoly.Binaries.Win64.DeadPolyServer\.exe' | head -1; }
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game="$(game_pid)"
  # Bounded to fit S6_KILL_GRACETIME (10 s): wait up to 8 s for a running save.
  for _ in $(seq 1 32); do
    [ "$(cat "$STATE" 2>/dev/null)" = saving ] || break
    sleep 0.25
  done
  echo "Stopping DeadPoly (pid ${game:-none}): no save on exit, the world was last saved by the autosave ($(cat "$STATE" 2>/dev/null))"
  cleanup
  sleep 0.5
  exit 0
}
cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # has exited (or crashed) by now, or does not save anyway, so kill Wine at once.
  pkill -KILL -u "$(id -u)" -f '\.exe( |$)|wineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
}
trap stop_server TERM INT
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored (Wine unblocks HUP in some threads but installs no handler,
# so an inherited "ignore" holds).
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# stdout repeats the log file, so it is dropped; the log file goes to this
# script's output (s6-log, Loki, svc-metrics) without CRs.
cd /game/DeadPoly/Binaries/Win64
term_blocked wine "$GAME_BIN" DeadPoly "-Port=$PORT" -log -nosteam >/dev/null 2>&1 &
SERVER_PID=$!
cd /game

# Log filter:
# - CRs stripped.
# - Dropped: lines an idle server repeats forever (EOS "TickTracker Tick is
#   delayed" every 10 s, the session heartbeat and metrics HTTP lines every 30 s).
# - Save state for the stop hook. An autosave (every 5 minutes, ~0.15 s)
#   logs "Auto-Backup successful: Server_bak0/Slot" (EasyMultiSave copies the
#   last save aside first), "Slot Info saved: Server", "Auto-Backup
#   successful: Server_bak0/Level", then "Level and Game Actors have been
#   saved". A new world logs "New world detected, starting a new save" first.
(
  trap '' TERM INT HUP
  # Wait for this run's log file: the server moves the old one aside first.
  for _ in $(seq 1 240); do
    [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.5
  done
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
) | (
  trap '' TERM INT HUP
  exec sed -u -E -e 's/\r$//' \
    -e '/\[LogEOSRTC\] TickTracker Tick is delayed/d' \
    -e '/HttpRequestComplete: Finished successful HTTP request for operation (HeartbeatSession|SendBackendEvent) /d'
) | (
  trap '' TERM INT HUP
  while IFS= read -r line; do
    case "$line" in
      *"LogEasyMultiSave: Auto-Backup successful:"*|*"LogEasyMultiSave: Slot Info saved"*|*"starting a new save"*) echo saving >"$STATE" ;;
      *"LogEasyMultiSave: Level and Game Actors have been saved"*) echo saved >"$STATE" ;;
    esac
    printf '%s\n' "$line"
  done
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "DeadPoly exited with code $RC"
exit "$RC"
