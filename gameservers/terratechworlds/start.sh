#!/bin/bash
set -e

# TerraTech Worlds dedicated server (Windows only, UE 5.4, run under distro
# Wine, headless apart from a private Xvfb for the console). Steam app 2533070
# (anonymous SteamCMD, Windows platform); the game is app 2313330.
#   7777/udp - game port (TTW_PORT, "Port" in dedicated_server_config.json).
# Nothing else is bound: no Steam query port, no A2S, no RCON. The server's
# EOS login fails without credentials ("Unable to Login() user (0) due to
# missing auth parameters"), so it is not listed anywhere and players join
# by address; the port numbers inside and outside need not match.
#
# Tested 2026-12-29 on build 23014252 (ProjectVersion 0.8-unstable.3,
# JUST-113). A start takes about 10 s from launch to a playable world on a
# warm disk; the first start also creates the Wine prefix (~1.3 GB).
#
# Settings: dedicated_server_config.json in the install root, edited in place
# at every start (a Steam validate puts the stock file back). Only the keys
# below are managed; the planet rules keep the values the install ships.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=2313330

GAME_EXE=TT2Server-Win64-Shipping.exe
GAME_BIN=/game/TT2/Binaries/Win64/$GAME_EXE
CONFIG=/game/dedicated_server_config.json
SAVED=/game/TT2/Saved
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/TT2.log"

if [ ! -f "$GAME_BIN" ] || [ ! -f "$CONFIG" ]; then
  echo "ERROR: $GAME_BIN or $CONFIG is missing; the install did not complete" >&2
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

PORT="$(int_setting TTW_PORT 7777 1024 65535)"
# The server takes 1 to 8 players ("SlotCount"); the platform passes 0 for
# "the size's maximum".
[ "${TTW_MAX_PLAYERS:-}" = 0 ] && TTW_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting TTW_MAX_PLAYERS 8 1 8)"

# Planet for a new world: Niburu (the stock default, map Alpha_04) or Phaeton
# (a procedural planet, map ProGen). The log's "Browse:" line shows which one
# loaded. A saved world carries its own map.
case "$(printf '%s' "${TTW_MAP:-Niburu}" | tr '[:upper:]' '[:lower:]')" in
  niburu) MAP=Niburu ;;
  phaeton) MAP=Phaeton ;;
  *) echo "WARNING: TTW_MAP='${TTW_MAP}' is not Niburu or Phaeton; using Niburu" >&2; MAP=Niburu ;;
esac

# The world file is Saved/WorldSaves/AutoSave_Server_<Slot>_*.tera; at start
# the server loads the newest valid file of that slot. The slot stays fixed so
# every start resumes the same world.
SLOT=bipops
# The game's own backups (".bak_N" copies of the world file, at most one per
# BackupInterval when it saves) live next to the world; BipOps snapshots
# already keep history, so two are enough.
MAX_BACKUPS=2
BACKUP_INTERVAL=3600

tmp="$(mktemp "/game/.ttw-config.XXXXXX")"
jq --argjson port "$PORT" --argjson slots "$MAX_PLAYERS" --arg map "$MAP" --arg slot "$SLOT" \
  --argjson backups "$MAX_BACKUPS" --argjson interval "$BACKUP_INTERVAL" \
  '.Port = $port | .SlotCount = $slots | .Map = $map | .Slot = $slot | .Password = ""
   | .MaxBackupCount = $backups | .BackupInterval = $interval' "$CONFIG" >"$tmp"
mv -f "$tmp" "$CONFIG"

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

# The server renames the last log to TT2-backup-<time>.log at each start;
# keep five. Crash reports (a minidump each) are kept for the last three.
mkdir -p "$LOG_DIR"
ls -1t "$LOG_DIR"/TT2-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
ls -1dt "$SAVED"/Crashes/*/ 2>/dev/null | tail -n +4 | while read -r old; do rm -rf "$old"; done
touch "$LOG_DIR/.launch"

world="$(ls -1t "$SAVED"/WorldSaves/AutoSave_Server_"$SLOT"_*.tera 2>/dev/null | head -1 || true)"
if [ -n "$world" ]; then
  world_state="saved world $(basename "$world")"
else
  world_state="new world on $MAP (first save once a player is on)"
fi
echo "Starting TerraTech Worlds: $world_state, port $PORT/udp, max players $MAX_PLAYERS"

# Stop: a console Ctrl+C. The server handles it as a clean engine exit (world
# torn down, "Log file closed" about 1.5 s later); the game's code has an
# "Auto-saving on game exit" path, but an empty server never saves (its
# autosave stays paused with nobody on), so a save on exit could not be
# proven. Wine delivers SIGINT as a console Ctrl+C only when the server has a
# console, and Wine creates one only with a display; without one the same
# SIGINT kills it on the spot. SIGTERM and SIGHUP from s6 and bip-stop-game
# would kill it, so the server (and its Xvfb) start with TERM blocked and HUP
# ignored.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game=$(pgrep -f '^Z:.game.TT2.Binaries.Win64.TT2Server-Win64-Shipping\.exe' || true)
  echo "Stopping TerraTech Worlds: sending Ctrl+C to the server (pid ${game:-none})"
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

# stdout stays empty (the shipping build logs only to its file), so the log
# file goes to this script's output (s6-log, Loki, svc-metrics) without CRs
# and without the ~70 "Registering network metrics listener" lines of each boot.
term_blocked wine "$GAME_BIN" -log -nullrhi >/dev/null 2>&1 &
SERVER_PID=$!

# Wait for this run's log file: the server moves the old one aside first.
wait_for_log() {
  for _ in $(seq 1 240); do
    [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && return 0
    kill -0 "$SERVER_PID" 2>/dev/null || return 1
    sleep 0.5
  done
  return 1
}

(
  trap '' TERM INT HUP
  wait_for_log || true
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
) | (trap '' TERM INT HUP; exec sed -u -e 's/\r$//' -e '/LogNet: Registering network metrics listener /d') &

# Ready signal. The game logs no ready line at normal verbosity: the world is
# up at "Bringing up level for play", then the planet's streaming levels
# activate ("ActivateLevel ...") and the game loop starts about 5 s after the
# last one (its first autosave tick, seen with LogSaveLoad at VeryVerbose,
# which logs every frame and is far too noisy to keep on). So the server
# counts as ready once the world is up and no level has activated for 10 s.
(
  trap '' TERM INT HUP
  wait_for_log || exit 0
  levels=-1
  quiet=0
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    if grep -q 'Bringing up level for play' "$LOG" 2>/dev/null; then
      n=$(grep -c 'LogLevel: ActivateLevel' "$LOG" 2>/dev/null || true)
      if [ "$n" = "$levels" ]; then
        quiet=$((quiet + 1))
      else
        levels="$n"
        quiet=0
      fi
      if [ "$quiet" -ge 10 ]; then
        echo "TerraTech Worlds server is ready: world loaded, accepting players on port $PORT/udp"
        exit 0
      fi
    fi
    sleep 1
  done
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "TerraTech Worlds exited with code $RC"
exit "$RC"
