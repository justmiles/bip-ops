#!/bin/bash
set -e

# Desynced dedicated server (Windows only, UE 5, run under distro Wine with a
# private Xvfb for its console). Steam app 2943070 (anonymous SteamCMD,
# Windows platform); the game is app 1450900.
#   10099/udp - game port (DESYNCED_PORT, -Port)
#   27015/udp - Steam query port (DESYNCED_QUERY_PORT, -QueryPort): A2S and the
#               Steam server list. Steam advertises both numbers as they are
#               inside the container, so the outside ports must match.
# No TCP port, no RCON.
#
# Tested 2026-12-29 on build 27024008 (game version 1.0.18485, JUST-117).
# A start takes a few seconds from launch to a loaded world; the first start
# also creates the Wine prefix and downloads Valve's Steamworks redist.
#
# Settings: the server takes them only on its command line, as JSON-like text
# with single quotes (-SessionSettings="{...}" and -GameSettings="{...}"); the
# stock DedicatedServerLauncher.exe builds the same command line. Session
# settings apply at every start; game settings only when a new world is made
# (a saved world keeps the ones it was made with).

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=1450900

GAME_EXE=DesyncedServer.exe
BIN_DIR=/game/Desynced/Binaries/Win64
SAVE_DIR=/game/saves
SAVE="$SAVE_DIR/world.desynced"
SAVE_WIN='Z:\game\saves\world.desynced'
STEAMWORKS=/game/.steamworks
WINECON=/usr/lib/bipops/winecon.exe

if [ ! -f "$BIN_DIR/$GAME_EXE" ]; then
  echo "ERROR: $BIN_DIR/$GAME_EXE is missing; the install did not complete" >&2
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

# A decimal from min to max, printed with one decimal place.
dec_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+(\.[0-9]+)?$ ]] || ! awk -v v="$value" -v a="$min" -v b="$max" 'BEGIN { exit !(v >= a && v <= b) }'; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a number from $min to $max; using $default" >&2
    value="$default"
  fi
  awk -v v="$value" 'BEGIN { printf "%.1f", v }'
}

bool_setting() { # name default -> true|false
  case "$(printf '%s' "${!1:-$2}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|on) echo true ;;
    0|false|no|off) echo false ;;
    *) echo "WARNING: $1='${!1}' is not true or false; using $2" >&2; echo "$2" ;;
  esac
}

# A string value for the settings text. The server swaps the single quotes
# for double quotes and reads the result as JSON, so a quote, apostrophe or
# backslash in a name or password would end the string early or change other
# settings. JSON escapes keep each one literal (proven with the name
# Bob's "Base" {1}, a\b: x, which A2S and the Steam list show unchanged).
# Control characters are dropped.
json_text() {
  local s
  s="$(printf '%s' "$1" | tr -d '\000-\037\177')"
  s="${s//\\/\\\\}"
  s="${s//\"/\\u0022}"
  s="${s//\'/\\u0027}"
  printf "'%s'" "$s"
}

PORT="$(int_setting DESYNCED_PORT 10099 1024 65535)"
QUERY_PORT="$(int_setting DESYNCED_QUERY_PORT 27015 1024 65535)"
if [ "$QUERY_PORT" = "$PORT" ]; then
  echo "ERROR: DESYNCED_PORT and DESYNCED_QUERY_PORT are both $PORT; they must differ" >&2
  exit 1
fi
# The game takes 2 to 999 players ("players", default 16); the platform passes
# 0 for "the size's maximum".
[ "${DESYNCED_MAX_PLAYERS:-}" = 0 ] && DESYNCED_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting DESYNCED_MAX_PLAYERS 8 2 999)"
SERVER_NAME="${DESYNCED_SERVER_NAME:-BipOps Desynced Server}"
SERVER_NAME="${SERVER_NAME:0:64}"
PUBLIC="$(bool_setting DESYNCED_PUBLIC true)"
RUN_EMPTY="$(bool_setting DESYNCED_RUN_WITHOUT_PLAYERS false)"

session="{'name': $(json_text "$SERVER_NAME"), 'players': $MAX_PLAYERS"
if [ -n "${DESYNCED_PASSWORD:-}" ]; then
  session+=", 'password': $(json_text "$DESYNCED_PASSWORD")"
fi
if [ "$PUBLIC" = true ]; then
  session+=", 'visibility': 'public'"
else
  session+=", 'visibility': 'private'"
fi
session+=", 'run_without_players': $RUN_EMPTY}"

# Game settings: only read when the server makes a new world. The values are
# stored in the save (checked by decoding it), so a saved world keeps them.
# Seed 0 lets the game pick one.
SEED="$(int_setting DESYNCED_SEED 0 0 2147483647)"
HOSTILITY="$(printf '%s' "${DESYNCED_HOSTILITY:-aggressive}" | tr '[:upper:]' '[:lower:]')"
case "$HOSTILITY" in
  none) PEACEFUL=0 ;;
  passive) PEACEFUL=1 ;;
  aggressive) PEACEFUL=2 ;;
  swarm) PEACEFUL=3 ;;
  *) echo "WARNING: DESYNCED_HOSTILITY='$HOSTILITY' is not none, passive, aggressive or swarm; using aggressive" >&2
     HOSTILITY=aggressive; PEACEFUL=2 ;;
esac
DIFFICULTY="$(dec_setting DESYNCED_DIFFICULTY 1.0 0.2 4.0)"
RESOURCES="$(dec_setting DESYNCED_RESOURCE_RICHNESS 1.0 0.5 4.0)"
DAY_NIGHT="$(bool_setting DESYNCED_DAY_NIGHT true)"

game="{'peaceful': $PEACEFUL, 'difficulty': $DIFFICULTY, 'resource_amt': $RESOURCES, 'enable_day_night': $DAY_NIGHT"
[ "$SEED" != 0 ] && game+=", 'seed': $SEED"
game+="}"

# --- Steam ------------------------------------------------------------------

# The server's Steam game server API needs the 64-bit Steam client files next
# to its exe; the install ships none. Without them it logs no error, binds no
# query port and is not listed (joining by address still works). They come
# from Valve's own anonymous Steamworks SDK redist, app 1007.
echo "Updating the Steamworks redist (app 1007)..."
mkdir -p "$STEAMWORKS"
if ! HOME=/home/bipops /usr/lib/steamcmd/steamcmd.sh +@sSteamCmdForcePlatformType windows +force_install_dir "$STEAMWORKS" \
    +login anonymous +app_update 1007 +quit >/tmp/steamworks-update.log 2>&1; then
  echo "WARNING: the Steamworks redist update failed; using the files already there" >&2
  tail -n 5 /tmp/steamworks-update.log >&2 || true
fi
for dll in steamclient64.dll tier0_s64.dll vstdlib_s64.dll; do
  if [ -f "$STEAMWORKS/$dll" ]; then
    cmp -s "$STEAMWORKS/$dll" "$BIN_DIR/$dll" || cp -f "$STEAMWORKS/$dll" "$BIN_DIR/$dll"
  else
    echo "WARNING: $STEAMWORKS/$dll is missing: the server will not be listed on Steam" >&2
  fi
done

# --- Wine -------------------------------------------------------------------

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm
# shim so the game can still save on stop; cleanup kills it afterwards.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

mkdir -p "$SAVE_DIR"
if [ -f "$SAVE" ]; then
  echo "Starting Desynced: saved world $(basename "$SAVE") ($(stat -c %s "$SAVE") bytes), port $PORT/udp, query port $QUERY_PORT/udp, max players $MAX_PLAYERS, public $PUBLIC"
else
  echo "Starting Desynced: new world (hostility $HOSTILITY, difficulty $DIFFICULTY, resources $RESOURCES, day/night $DAY_NIGHT, seed ${SEED/#0/random}), port $PORT/udp, query port $QUERY_PORT/udp, max players $MAX_PLAYERS, public $PUBLIC"
fi

# Stop: a console Ctrl+C. The server prints "Game was auto saved to: ..." and
# "Shutting down server ..." and exits within a second. Wine delivers SIGINT
# as a console Ctrl+C only when the server has a real console, which needs
# wineconsole and a display; without one the same SIGINT kills it unsaved.
# Closing the console aborts it without a save, so the server, its console and
# its Xvfb start with TERM blocked and HUP ignored.
game_pid() { pgrep -u "$(id -u)" -f "^$GAME_EXE( |\$)" | head -1; }
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game="$(game_pid)"
  echo "Stopping Desynced: sending Ctrl+C to the server (pid ${game:-none}) to save and shut down"
  [ -n "$game" ] && kill -INT "$game" 2>/dev/null
  # Bounded to fit S6_KILL_GRACETIME (10 s): wait up to 8 s for the exit.
  for _ in $(seq 1 32); do
    [ -n "$game" ] && kill -0 "$game" 2>/dev/null || break
    sleep 0.25
  done
  sleep 0.5 # let winecon print the last console lines
  cleanup
  exit 0
}
cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # has exited (or crashed) by now, so kill what is left of Wine at once.
  pkill -KILL -u "$(id -u)" -f '\.exe( |$)|wineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
}
trap stop_server TERM INT
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored (Wine unblocks HUP in some threads but installs no handler,
# so an inherited "ignore" holds).
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}
# The same with TERM ignored as well, for the server and its console. A TERM
# that is only blocked stays pending, and Wine threads that do not block it
# still take it: a TERM to conhost made the console drop the later Ctrl+C (no
# save at all), and one to the server stalled Steam's shutdown after the save
# (10 s until bip-stop-game killed it). An ignored TERM is discarded on arrival.
term_ignored() {
  perl -MPOSIX -e '$SIG{HUP} = $SIG{TERM} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# Private display, only so that Wine gives the server a console (see Stop).
export DISPLAY=:97
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X97-lock
term_blocked Xvfb :97 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X97 ] && break
  sleep 0.2
done

# The server runs from its own folder (the stock launcher does the same). Its
# console output (with -stdout) goes to the console window only; winecon
# copies it to this script's output below. The session settings, password
# included, are only in the process list, never echoed by this script.
cd "$BIN_DIR"
term_ignored wineconsole "$GAME_EXE" "$SAVE_WIN" -stdout "-Port=$PORT" "-QueryPort=$QUERY_PORT" \
  "-SessionSettings=$session" "-GameSettings=$game" >/dev/null 2>&1 &
cd /game

SERVER_PID=""
for _ in $(seq 1 120); do
  SERVER_PID="$(game_pid)"
  [ -n "$SERVER_PID" ] && break
  sleep 0.5
done
if [ -z "$SERVER_PID" ]; then
  echo "ERROR: $GAME_EXE did not start" >&2
  cleanup
  exit 1
fi

# Console -> log (s6-log, Loki, svc-metrics). The server prints its session
# settings at boot ("[BOOT] Successfully read SessionSettings from command
# line: {...}"), password included: the sed masks it (the escaped form the
# server prints), and mask-secrets masks the raw value anywhere else. The
# ready line is printed here, from the same stream: after the server says it
# is running and the scenario's Lua package has loaded, and for a saved world
# once it says the save loaded.
(
  trap '' TERM INT HUP
  exec wine "$WINECON" tail "$GAME_EXE" 2>/dev/null
) | (
  trap '' TERM INT HUP
  exec sed -u -E 's/("password": ")([^"\\]|\\.)*"/\1***"/g'
) | (
  trap '' TERM INT HUP
  exec /gameservers/_shared/mask-secrets DESYNCED_PASSWORD
) | (
  trap '' TERM INT HUP
  running=0 lua=0 loading=0 loaded=0 ready=0
  while IFS= read -r line; do
    printf '%s\n' "$line"
    case "$line" in
      *"[BOOT] Running dedicated server"*) running=1 ;;
      *"[BOOT] Loading mod package: Main/Freeplay"*) lua=1 ;;
      *"[BOOT] Loading save game from command line"*) loading=1 ;;
      *"[BOOT] Successfully loaded save game"*) loaded=1 ;;
    esac
    if [ "$ready" = 0 ] && [ "$running" = 1 ] && [ "$lua" = 1 ] && { [ "$loading" = 0 ] || [ "$loaded" = 1 ]; }; then
      ready=1
      echo "Desynced server is ready: accepting players on port $PORT/udp (Steam query port $QUERY_PORT/udp)"
    fi
  done
) &

set +e
while kill -0 "$SERVER_PID" 2>/dev/null; do
  sleep 1 &
  wait $!
done
set -e
sleep 1
cleanup
echo "Desynced exited"
exit 1
