#!/bin/bash
set -e

# Voyagers of Nera dedicated server (Windows only, UE5, run under distro
# Wine). Steam app 3937860 (anonymous SteamCMD, Windows platform); the game is
# app 2686630.
#   7777/udp - game port (NERA_PORT, "-Port=").
#   7778/udp - beacon port, always the game port + 1 (the server derives it).
# The server lists itself with Epic Online Services (Redpoint EOS, no Steam
# listing, no query port, no RCON) under the public address EOS sees and its
# own port numbers, so the platform publishes both ports with the same number
# inside and outside.
#
# Tested 2026-12-29 on build 27490480 (game data 0.16.16.52366, JUST-107). A
# start takes about 20 s from launch to the ready line on a warm disk; the
# first start also creates the Wine prefix (~1.3 GB).
#
# Settings: PersistedData/CustomConfig/CustomHostServerUserSettings.ini (name,
# password, slots, autosave), rewritten from the environment at every start.
# The game rules file next to it (CustomGameUserSettings.ini) is left as the
# server writes it: no rule could be read back without a game client.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=2686630

GAME_EXE=BoatGameServer-Win64-Shipping.exe
GAME_BIN=/game/BoatGame/Binaries/Win64/$GAME_EXE
SAVED=/game/BoatGame/Saved
CONFIG_DIR="$SAVED/PersistedData/CustomConfig"
HOST_SETTINGS="$CONFIG_DIR/CustomHostServerUserSettings.ini"
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/BoatGame.log"

if [ ! -f "$GAME_BIN" ]; then
  echo "ERROR: $GAME_BIN is missing; the install did not complete" >&2
  exit 1
fi

int_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a whole number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$value"
}

PORT="$(int_setting NERA_PORT 7777 1024 65534)"
# The server takes 1 to 10 players; the platform passes 0 for "the size's maximum".
[ "${NERA_MAX_PLAYERS:-}" = 0 ] && NERA_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting NERA_MAX_PLAYERS 10 1 10)"
# The server's own range is 10 to 900 s (default 300). A stop does not save
# (see Stop), so the default here is short: a stop or crash loses at most this.
AUTOSAVE="$(int_setting NERA_AUTOSAVE_SECONDS 60 10 900)"

# Server name: letters, digits, spaces, '-' and '_' (the server sanitizes the
# name itself, and hosting guides report trouble in the server list with other
# symbols), up to 50 characters.
DEFAULT_NAME="BipOps-Nera"
SERVER_NAME="$(printf '%s' "${NERA_SERVER_NAME:-$DEFAULT_NAME}" | tr -c 'A-Za-z0-9 _-' ' ' | tr -s ' ' | cut -c1-50 | sed 's/^ //; s/ *$//')"
if [ -z "$SERVER_NAME" ]; then
  SERVER_NAME="$DEFAULT_NAME"
fi
if [ -n "${NERA_SERVER_NAME:-}" ] && [ "$SERVER_NAME" != "$NERA_SERVER_NAME" ]; then
  echo "WARNING: NERA_SERVER_NAME uses characters other than letters, digits, spaces, '-' and '_' (or is over 50 characters); using '$SERVER_NAME'" >&2
fi

# Join password: letters, digits, '-' and '_' (the hosting panel's rule). A
# password the server might not accept must not silently open the server, so
# the start fails instead.
PASSWORD="${NERA_PASSWORD:-}"
if [ -n "$PASSWORD" ] && ! [[ "$PASSWORD" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
  echo "ERROR: NERA_PASSWORD may only use letters, digits, '-' and '_' (up to 64); the server was not started so it does not run without a password" >&2
  exit 1
fi
export NERA_PASSWORD="$PASSWORD"

# Host settings file (CRLF, as the server writes it). Written through a temp
# file readable only by this user: it holds the password.
mkdir -p "$CONFIG_DIR" "$LOG_DIR"
tmp="$(mktemp "$CONFIG_DIR/.host.XXXXXX")"
printf '[/Script/BoatGame.BGCustomHostServerSettings]\r\nHostServerDisplayName=%s\r\nHostServerPassword=%s\r\nMaxPlayers=%s\r\nAutosaveTimerSeconds=%s\r\n' \
  "$SERVER_NAME" "$PASSWORD" "$MAX_PLAYERS" "$AUTOSAVE" >"$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$HOST_SETTINGS"

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm
# shim so the game can still exit cleanly on stop; cleanup kills it afterwards.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

# The server renames the last log to BoatGame-backup-<time>.log at each start;
# keep five.
ls -1t "$LOG_DIR"/BoatGame-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
touch "$LOG_DIR/.launch"

world="$(ls -d "$SAVED"/PersistedData/*/SaveManifest.json 2>/dev/null | head -1)"
if [ -n "$world" ]; then
  world_state="existing world $(basename "$(dirname "$world")")"
else
  world_state="new world (first save after $AUTOSAVE s)"
fi
echo "Starting Voyagers of Nera: name '$SERVER_NAME', $world_state, port $PORT/udp (beacon $((PORT + 1))/udp), max players $MAX_PLAYERS, autosave every ${AUTOSAVE}s, password $([ -n "$PASSWORD" ] && echo set || echo none)"

# Stop: there is no save on exit. Neither a console Ctrl+C nor any signal
# writes the world (tested: the save files keep their autosave mtime), and the
# shipping build has no save command, so a stop keeps what the last autosave
# wrote. The Ctrl+C still matters: it closes the EOS session (the server
# leaves the list at once) and never cuts a save in half. Wine delivers
# SIGINT as a console Ctrl+C only when the server has a console, and Wine
# creates one only with a display; without one the same SIGINT kills it on
# the spot. With the private display below, the server logs "Log file closed"
# about 4 s after the Ctrl+C, then the Wine process lingers 30+ s, so the hook
# moves on at that line. SIGTERM and SIGHUP from s6 and bip-stop-game would
# kill it, so the server (and its Xvfb) start with TERM blocked and HUP ignored.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game=$(pgrep -f '^Z:.game.BoatGame.Binaries.Win64.BoatGameServer-Win64-Shipping\.exe' || true)
  echo "Stopping Voyagers of Nera: sending Ctrl+C to the server (pid ${game:-none}); the world was last saved by the autosave"
  [ -n "$game" ] && kill -INT $game 2>/dev/null
  # Bounded to fit S6_KILL_GRACETIME (10 s): wait up to 8 s for the exit.
  for _ in $(seq 1 32); do
    grep -q 'Log file closed' "$LOG" 2>/dev/null && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
    [ -n "$game" ] && kill -0 $game 2>/dev/null || break
    sleep 0.25
  done
  cleanup
  sleep 1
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

# Private display, only so that Wine gives the server a console (see Stop).
export DISPLAY=:96
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X96-lock
term_blocked Xvfb :96 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X96 ] && break
  sleep 0.2
done

# stdout repeats the log file (block-buffered), so it is dropped; the log
# file goes to this script's output (s6-log, Loki, svc-metrics) without CRs.
term_blocked wine "$GAME_BIN" "-Port=$PORT" -log -LoggingInShippingEnabled=true >/dev/null 2>&1 &
SERVER_PID=$!

# Log filter:
# - The invite code ("HOSTING INVITE CODE: XXXXXXX", new at every start) lets
#   a player in without the password, so it is hidden when a password is set.
#   Without a password it stays visible: it is the quickest way to join.
# - Two lines repeat forever on an idle server and are dropped:
#   "LogCommonSession: Error: SearchingPlayer is invalid" (every 30 s) and the
#   game clock's "OnPerRealSecond Day/Night" ticks (every few seconds).
if [ -n "$PASSWORD" ]; then
  CODE_SED='s/(HOSTING INVITE CODE: ).*/\1(hidden: the server has a password; join by name or address)/'
else
  CODE_SED=''
fi
(
  trap '' TERM INT HUP
  # Wait for this run's log file: the server moves the old one aside first.
  for _ in $(seq 1 240); do
    [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.5
  done
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
) | /gameservers/_shared/mask-secrets NERA_PASSWORD |
  (trap '' TERM INT HUP; exec sed -u -E -e 's/\r$//' -e '/LogCommonSession: Error: SearchingPlayer is invalid$/d' -e '/LogBGGameClock: UBGGameClockComponent::OnPerRealSecond (Day|Night) /d' ${CODE_SED:+-e "$CODE_SED"}) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Voyagers of Nera exited with code $RC"
exit "$RC"
