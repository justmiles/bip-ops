#!/bin/bash
set -e

cd /game

# Enshrouded ships only a Windows dedicated-server binary. bip-ops runs it under
# the Wine build bundled with GE-Proton (wine-9.0 Staging with esync/fsync) rather
# than the distro Wine, because it delivers substantially better CPU performance
# for this title.
# https://discourse.cubecoders.com/t/configuration-with-enshrouded-high-load-and-poor-performance-with-resources-to-spare/9200/8
#
# We invoke GE-Proton's wine binary DIRECTLY instead of via the `proton` wrapper.
# `proton run` forces all Steamworks calls through Proton's lsteamclient shim,
# which requires a running Steam client and aborts on a headless dedicated server
# ("Assertion failed ... src-lsteamclient/steamclient_main.c"). Enshrouded ships
# its own standalone Steamworks redistributable (steamclient64.dll + steam_appid.txt),
# so once lsteamclient is out of the way the game initialises Steam on its own.
#
# The server reads enshrouded_server.json from the current working directory,
# which bip-ops renders to /game/enshrouded_server.json (see .bip-ops.yaml configs).

GE_DIR="/opt/${GE_PROTON_VERSION}/files"
WINE64="${GE_DIR}/bin/wine64"

export WINEDEBUG=-all
export WINEARCH=win64
export WINEESYNC=1
export WINEFSYNC=1
export SteamAppId=2278520

# Keep the Wine prefix on the /game volume so it persists across restarts and is
# only built once.
export WINEPREFIX=/game/.wine

# Use GE-Proton's runtime libraries and Wine DLLs.
export PATH="${GE_DIR}/bin:${PATH}"
export LD_LIBRARY_PATH="${GE_DIR}/lib64:${GE_DIR}/lib:${LD_LIBRARY_PATH}"

# Disable Proton's lsteamclient so the game loads its own steamclient64.dll.
export WINEDLLOVERRIDES="lsteamclient=d"

# Ensure the savegame/log directories exist (config saveDirectory is ./savegame)
mkdir -p /game/savegame /game/logs

# Create/initialise the prefix, then strip GE-Proton's lsteamclient shim and any
# registry redirect pointing at it so Enshrouded falls back to its bundled
# Steamworks SDK. These steps are idempotent and cheap on subsequent restarts.
"$WINE64" wineboot --init
find "$WINEPREFIX" -iname lsteamclient.dll -delete 2>/dev/null || true
"$WINE64" reg delete "HKCU\\Software\\Valve\\Steam\\ActiveProcess" /f >/dev/null 2>&1 || true

# --- Stop: Ctrl+C saves the world ---------------------------------------------
# The server saves and exits on a console Ctrl+C ("Trigger gameflow shutdown,
# exit: Ctrl_C"; Wine turns SIGINT into one) in about a second. A container stop
# TERMs every process instead, and wineserver dies on TERM and takes the game
# with it, so before JUST-391 a stop lost everything since the last autosave.
# So: the wineserver runs with the noterm shim, the game starts with TERM
# blocked and HUP ignored, and this script's trap sends the game INT. See
# gameservers/vrising/start.sh and gameservers/returntomoria/start.sh.
WINESERVER="${GE_DIR}/bin/wineserver"
"$WINESERVER" -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so "$WINESERVER" -p

SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  echo "Stopping Enshrouded: saving the world..."
  local game
  game=$(pgrep -f '^/game/enshrouded_server\.exe' | head -n 1)
  echo "Sending Ctrl+C to the server (pid ${game:-none})"
  [ -n "$game" ] && kill -INT "$game" 2>/dev/null
  for _ in $(seq 1 40); do
    [ -n "$game" ] && kill -0 "$game" 2>/dev/null || break
    sleep 0.5
  done
  cleanup
  sleep 1
  exit 0
}

# The wineserver (noterm), Wine's helpers and the private Xvfb ignore or block
# TERM; end them now instead of waiting for s6's KILL.
cleanup() {
  "$WINESERVER" -k 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
}
trap stop_server TERM INT
# The container stop sends HUP right after TERM and takes down the log reader
# (SIGPIPE on the next echo); ignore both so stop_server can finish.
trap '' HUP PIPE

# TERM blocked (perl sigprocmask survives exec) and HUP ignored.
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# Private X display that outlives the TERM (s6 stops svc-x11 before the save
# would finish); cleanup kills it after the save.
export DISPLAY=:97
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X97-lock
term_blocked Xvfb :97 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X97 ] && break
  sleep 0.2
done

# Follow the server's own log file (it holds the same lines as its console),
# so the stdout pipe can go away during a stop without hurting the game.
LOG_FILE=/game/logs/enshrouded_server.log
[ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" /game/logs/enshrouded_server.prev.log
: >"$LOG_FILE"

echo "Starting Enshrouded: $WINE64 /game/enshrouded_server.exe"
term_blocked "$WINE64" /game/enshrouded_server.exe >/dev/null 2>&1 &
SERVER_PID=$!

(
  trap '' TERM INT HUP
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Enshrouded exited with code $RC"
exit "$RC"
