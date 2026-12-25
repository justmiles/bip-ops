#!/bin/bash
set -e

# V Rising dedicated server (Windows only, Unity IL2CPP, run under distro Wine).
# https://github.com/StunlockStudios/vrising-dedicated-server-instructions
# Steam app 1829350 (anonymous SteamCMD, Windows platform); the game is 1604030.
#   27015/udp - game port (VR_GAME_PORT)
#   27016/udp - Steam query port (VR_QUERY_PORT); A2S answers here
# Both are advertised to the server list, so publish them with the same
# external and internal numbers.
#
# Host settings come from VR_* environment variables, which the server reads
# itself (they override ServerHostSettings.json). This script validates them and
# fills in defaults. The password is never put on the command line or logged.
#
# The server needs a window driver even in batch mode ("Failed to create batch
# mode window", then exit 1). It gets its own Xvfb from this script rather than
# the container's (usex: false): on container stop s6 takes svc-x11 down
# before the game has saved, and the save on stop never happens.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
export SteamAppId=1604030

DATA=/game/save-data
SETTINGS="$DATA/Settings"
LOG_DIR=/game/logs
LOG_FILE="$LOG_DIR/VRisingServer.log"
STREAMING=/game/VRisingServer_Data/StreamingAssets

int_setting() {
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$value"
}

bool_setting() {
  local name="$1" default="$2"
  local value="${!name:-$default}"
  case "${value,,}" in
    true | 1 | yes) echo true ;;
    false | 0 | no) echo false ;;
    *)
      echo "WARNING: $name='$value' is not true or false; using $default" >&2
      echo "$default"
      ;;
  esac
}

# A preset must name a file that ships with the server; blank means none.
preset_setting() {
  local name="$1" dir="$2"
  local value="${!name:-}"
  if [ -n "$value" ] && [ ! -f "$dir/$value.json" ]; then
    echo "WARNING: $name='$value' is not one of: $(cd "$dir" && ls *.json | sed 's/\.json$//' | tr '\n' ' '); using none" >&2
    value=""
  fi
  echo "$value"
}

export VR_NAME="${VR_NAME:-BipOps V Rising Server}"
export VR_DESCRIPTION="${VR_DESCRIPTION:-}"
export VR_PASSWORD="${VR_PASSWORD:-}"
VR_GAME_PORT="$(int_setting VR_GAME_PORT 27015 1 65535)"
VR_QUERY_PORT="$(int_setting VR_QUERY_PORT 27016 1 65535)"
VR_MAX_USERS="$(int_setting VR_MAX_USERS 10 1 40)"
VR_MAX_ADMINS="$(int_setting VR_MAX_ADMINS 4 0 40)"
VR_LIST_ON_STEAM="$(bool_setting VR_LIST_ON_STEAM true)"
VR_LIST_ON_EOS="$(bool_setting VR_LIST_ON_EOS true)"
VR_LOWER_FPS_WHEN_EMPTY="$(bool_setting VR_LOWER_FPS_WHEN_EMPTY true)"
VR_SAVE_INTERVAL="$(int_setting VR_SAVE_INTERVAL 120 30 3600)"
VR_SAVE_COUNT="$(int_setting VR_SAVE_COUNT 20 1 100)"
VR_PRESET="$(preset_setting VR_PRESET "$STREAMING/GameSettingPresets")"
VR_DIFFICULTY_PRESET="$(preset_setting VR_DIFFICULTY_PRESET "$STREAMING/GameDifficultyPresets")"
export VR_GAME_PORT VR_QUERY_PORT VR_MAX_USERS VR_MAX_ADMINS VR_LIST_ON_STEAM VR_LIST_ON_EOS VR_LOWER_FPS_WHEN_EMPTY VR_SAVE_INTERVAL VR_SAVE_COUNT VR_PRESET VR_DIFFICULTY_PRESET
# The save name is a folder name; keep it to safe characters.
VR_SAVE_NAME="${VR_SAVE_NAME:-world1}"
if ! [[ "$VR_SAVE_NAME" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
  echo "WARNING: VR_SAVE_NAME may only use letters, digits, '-' and '_' (got '$VR_SAVE_NAME'); using world1" >&2
  VR_SAVE_NAME=world1
fi
export VR_SAVE_NAME
# Bind every interface; RCON stays off (the stop path below does not need it).
export VR_ADDRESS=0.0.0.0
export VR_RCON_ENABLED=false

mkdir -p "$SETTINGS" "$LOG_DIR"

# adminlist.txt: add the Steam IDs from VRISING_ADMIN_STEAMIDS (comma or space
# separated SteamID64s). Lines already in the file are kept, so admins added by
# hand survive a restart. The server rereads the file without a restart.
ADMIN_LIST="$SETTINGS/adminlist.txt"
touch "$ADMIN_LIST"
for id in ${VRISING_ADMIN_STEAMIDS//,/ }; do
  if ! [[ "$id" =~ ^[0-9]{17}$ ]]; then
    echo "Ignoring VRISING_ADMIN_STEAMIDS entry '$id' (not a 17-digit SteamID64)"
    continue
  fi
  tr -d '\r' <"$ADMIN_LIST" | grep -qx "$id" || echo "$id" >>"$ADMIN_LIST"
done

# The server uses Burst code built for AVX; without AVX it crashes at load.
BURST="/game/VRisingServer_Data/Plugins/x86_64/lib_burst_generated.dll"
if ! grep -qw avx /proc/cpuinfo && [ -f "$BURST" ]; then
  echo "CPU has no AVX: disabling the Burst library"
  mv -f "$BURST" "$BURST.disabled"
fi

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# Wine block-buffers the console output, so follow the -logFile instead.
# Start from an empty file and keep the previous one.
[ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$LOG_DIR/VRisingServer.prev.log"
: >"$LOG_FILE"

echo "Starting V Rising ($(cut -d' ' -f2 /game/VERSION 2>/dev/null)): save '$VR_SAVE_NAME', game port $VR_GAME_PORT/udp, query port $VR_QUERY_PORT/udp, up to $VR_MAX_USERS players, preset '${VR_PRESET:-none}', difficulty '${VR_DIFFICULTY_PRESET:-none}'"

# Stop: the server saves the world on Ctrl+C (Wine turns SIGINT into a console
# Ctrl+C event: "SaveOnExit() - Saving the world on exit!") and exits in about
# 5 seconds. SIGTERM and SIGHUP kill it without a save. s6 and bip-stop-game
# send them to every process, so the server starts with TERM blocked and HUP
# ignored (term_blocked below), and this script's trap sends it INT instead.
# The bipops-ui HCL raises S6_KILL_GRACETIME so the save finishes before the
# KILL. The save is written 2-4 seconds after the stop request.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  echo "Stopping V Rising: saving the world..."
  # Wine runs the game as its own process ("Z:\game\VRisingServer.exe ...");
  # $SERVER_PID is the shell running the Wine launcher, which exits when the
# game does.
  local game
  game=$(pgrep -f '^Z:.game.VRisingServer\.exe' || true)
  echo "Sending Ctrl+C to the server (pid ${game:-none})"
  [ -n "$game" ] && kill -INT $game 2>/dev/null || true
  for _ in $(seq 1 60); do
    [ -n "$game" ] && kill -0 $game 2>/dev/null || break
    sleep 0.5
  done
  cleanup
  sleep 1
  exit 0
}

# Wine's helpers (wineserver, services, the dbus session Wine autolaunches)
# inherited the TERM block too; end them and the private Xvfb now instead of
# waiting for s6's KILL.
cleanup() {
  wineserver -k 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
}
trap stop_server TERM INT
# The container stop sends HUP right after TERM and takes down the log reader
# (SIGPIPE on the next echo); ignore both so stop_server can finish (wait for
# the save, then clean up).
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored. The container stop also sends HUP, which kills the server
# at once without a save; Wine unblocks HUP in some threads but installs no
# handler for it, so an inherited "ignore" holds.
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# Private X display that outlives a TERM; cleanup kills it after the save.
export DISPLAY=:97
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X97-lock
term_blocked Xvfb :97 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X97 ] && break
  sleep 0.2
done

term_blocked wine /game/VRisingServer.exe \
  -persistentDataPath 'Z:\game\save-data' \
  -logFile 'Z:\game\logs\VRisingServer.log' >/dev/null 2>&1 &
SERVER_PID=$!

# The server prints its host settings, password fields included, and logs
# each environment override with its value ("'Password' ... overridden by
# ... 'VR_PASSWORD' - New value: <password>"). The log goes to Loki, so mask
# both. The filter ignores TERM and HUP so it still drains the last lines
# after a stop.
(
  trap '' TERM INT HUP
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null |
    sed -u -E \
      -e 's/("[A-Za-z]*Password": *)"[^"]*"/\1"****"/g' \
      -e "s/('[A-Za-z.]*Password'.* - New value: ).*/\1****/"
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "V Rising exited with code $RC"
exit "$RC"
