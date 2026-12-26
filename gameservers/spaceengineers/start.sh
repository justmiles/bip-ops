#!/bin/bash
set -e

# Space Engineers dedicated server (Windows only, .NET Framework, run under
# distro Wine with its Mono). Steam app 298740 (anonymous, Windows platform);
# the game is 244850.
#   27016/udp - game port (SE_PORT). Steam A2S answers on the same port.
# Publish it with the same number outside and inside.
#
# Settings: se-config.pl writes SpaceEngineers-Dedicated.cfg from SE_* variables
# at every start and patches the managed keys into an existing world's
# Sandbox_config.sbc (the world's own settings win over the .cfg there). See
# README.md for which settings apply to a new world only.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
export SteamAppId=244850
unset DISPLAY

HERE=/gameservers/spaceengineers
SERVER_DIR=/game/DedicatedServer64
EXE="$SERVER_DIR/SpaceEngineersDedicated.exe"
DATA=/game/se-data
PREMADE_STAGE=/game/se-premade
CONTENT_WORLDS=/game/Content/CustomWorlds
READY_MARK="$WINEPREFIX/.bipops-se-ready"

if [ ! -f "$EXE" ]; then
  echo "ERROR: $EXE is missing: the server install is incomplete" >&2
  exit 1
fi

export SE_PORT="${SE_PORT:-27016}"
if ! [[ "$SE_PORT" =~ ^[0-9]+$ ]] || [ "$SE_PORT" -lt 1 ] || [ "$SE_PORT" -gt 65535 ]; then
  echo "WARNING: SE_PORT='$SE_PORT' is not a port number; using 27016" >&2
  export SE_PORT=27016
fi

# The world name is also its folder under Saves/: keep it to safe characters.
SE_WORLD_NAME="${SE_WORLD_NAME:-BipOps World}"
if ! [[ "$SE_WORLD_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9\ _.-]{0,63}$ ]] || [[ "$SE_WORLD_NAME" == *. ]]; then
  echo "WARNING: SE_WORLD_NAME may only use letters, digits, spaces, '.', '-' and '_' (got '$SE_WORLD_NAME'); using 'BipOps World'" >&2
  SE_WORLD_NAME="BipOps World"
fi
export SE_WORLD_NAME
WORLD_DIR="$DATA/Saves/$SE_WORLD_NAME"

# Starting scenario: a world folder that ships in Content/CustomWorlds. The
# world is either in the folder itself or (planet starts) in PC/, which the
# folder's .scf points to. Alien System ships only a console (XBox) world.
scenario_ok() {
  [[ "$1" != */* ]] && [ -n "$1" ] &&
    { [ -f "$CONTENT_WORLDS/$1/Sandbox.sbc" ] || [ -f "$CONTENT_WORLDS/$1/PC/Sandbox.sbc" ]; }
}
SE_SCENARIO="${SE_SCENARIO:-Star System}"
if ! scenario_ok "$SE_SCENARIO"; then
  valid=$(cd "$CONTENT_WORLDS" && for d in *; do scenario_ok "$d" && printf '%s, ' "$d"; done)
  echo "WARNING: SE_SCENARIO='$SE_SCENARIO' is not one of: ${valid%, }; using 'Star System'" >&2
  SE_SCENARIO="Star System"
fi

mkdir -p "$DATA/Saves"

# --- Wine prefix: created once and kept on the /game volume -----------------
# The server needs the Visual C++ 2015-2019 x64 runtime (it checks the
# registry key below and exits otherwise). Mono from the distro Wine is enough:
# .NET Framework 4.8 is not needed. winetricks needs a display for the
# installer, so it gets a private Xvfb that is stopped afterwards. The marker
# file is written only after the check passes, so an interrupted setup is
# simply repeated on the next start.
vcredist_ok() {
  grep -qiE '^\[Software\\\\Classes\\\\Installer\\\\Dependencies\\\\Microsoft\.VS\.VC_Runtime(Additional|Minimum)VSU_amd64,v14\]' \
    "$WINEPREFIX/system.reg" 2>/dev/null
}

setup_prefix() {
  local started=$SECONDS
  echo "Preparing the Wine prefix (first start only, about 2 minutes)..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true

  local display=:96
  pkill -KILL -u "$(id -u)" -f '^Xvfb :96' 2>/dev/null || true
  rm -f /tmp/.X96-lock
  Xvfb "$display" -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
  local xvfb=$!
  for _ in $(seq 1 50); do
    [ -e /tmp/.X11-unix/X96 ] && break
    sleep 0.2
  done
  echo "Installing the Visual C++ 2019 runtime (winetricks vcrun2019)..."
  DISPLAY="$display" winetricks -q vcrun2019 >/tmp/winetricks-vcrun2019.log 2>&1 || true
  wineserver -w || true
  kill "$xvfb" 2>/dev/null || true
  wait "$xvfb" 2>/dev/null || true
  echo "Wine prefix setup took $((SECONDS - started))s"
}

if [ ! -f "$READY_MARK" ] || ! vcredist_ok; then
  rm -f "$READY_MARK"
  setup_prefix
  if ! vcredist_ok; then
    echo "Visual C++ runtime check failed; recreating the Wine prefix and trying once more" >&2
    tail -n 20 /tmp/winetricks-vcrun2019.log >&2 || true
    wineserver -k 2>/dev/null || true
    rm -rf "$WINEPREFIX.failed"
    mv -f "$WINEPREFIX" "$WINEPREFIX.failed" 2>/dev/null || true
    setup_prefix
  fi
  if ! vcredist_ok; then
    echo "ERROR: the Visual C++ 2019 x64 runtime is not installed in $WINEPREFIX; the server cannot start." >&2
    tail -n 40 /tmp/winetricks-vcrun2019.log >&2 || true
    exit 1
  fi
  rm -rf "$WINEPREFIX.failed"
  touch "$READY_MARK"
fi

# --- Settings ----------------------------------------------------------------
if [ -f "$WORLD_DIR/Sandbox.sbc" ]; then
  echo "Loading world '$SE_WORLD_NAME'"
  rm -rf "$PREMADE_STAGE"
  export SE_PREMADE_PATH=""
  if [ -f "$WORLD_DIR/Sandbox_config.sbc" ]; then
    perl "$HERE/se-config.pl" world "$WORLD_DIR/Sandbox_config.sbc"
  else
    echo "WARNING: $WORLD_DIR has no Sandbox_config.sbc; world settings are left as saved" >&2
  fi
else
  # New world: the server copies the scenario and applies the .cfg session
  # settings. The scenario's mod list comes from its own Sandbox_config.sbc,
  # so stage a copy with SE_MODS applied.
  echo "Creating world '$SE_WORLD_NAME' from scenario '$SE_SCENARIO'"
  rm -rf "$PREMADE_STAGE"
  mkdir -p "$PREMADE_STAGE"
  cp -a "$CONTENT_WORLDS/$SE_SCENARIO" "$PREMADE_STAGE/"
  find "$PREMADE_STAGE/$SE_SCENARIO" -name Sandbox_config.sbc -print0 |
    while IFS= read -r -d '' f; do perl "$HERE/se-config.pl" mods "$f"; done
  export SE_PREMADE_PATH="Z:\\game\\se-premade\\$SE_SCENARIO"
fi
perl "$HERE/se-config.pl" cfg "$DATA/SpaceEngineers-Dedicated.cfg"

# Keep the last 5 server logs.
ls -1t "$DATA"/SpaceEngineersDedicated_*.log 2>/dev/null | tail -n +6 | while read -r f; do rm -f -- "$f"; done

echo "Starting Space Engineers ($(grep -o '"buildid"[[:space:]]*"[0-9]*"' /game/steamapps/appmanifest_298740.acf 2>/dev/null | grep -o '[0-9]*' || echo unknown build)): world '$SE_WORLD_NAME', port $SE_PORT/udp, password $([ -n "$SE_PASSWORD" ] && echo set || echo none)"

# --- Stop: Ctrl+C saves ------------------------------------------------------
# The server handles Ctrl+C (Wine turns SIGINT into a console Ctrl+C event)
# with a clean exit that saves the world ("Autosave in unload") in about a
# second. SIGTERM and SIGHUP kill it without a save; s6 and bip-stop-game send
# them to every process. So the server starts with TERM blocked and HUP
# ignored (term_blocked), and this script's trap sends it INT instead.
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  echo "Stopping Space Engineers: saving the world..."
  local game
  game=$(pgrep -f '^Z:.game.DedicatedServer64.SpaceEngineersDedicated\.exe' || true)
  echo "Sending Ctrl+C to the server (pid ${game:-none})"
  [ -n "$game" ] && kill -INT $game 2>/dev/null || true
  for _ in $(seq 1 120); do
    [ -n "$game" ] && kill -0 $game 2>/dev/null || break
    sleep 0.5
  done
  cleanup
  sleep 1
  exit 0
}

# Wine's helpers inherited the TERM block too; end them instead of waiting
# for s6's KILL.
cleanup() {
  wineserver -k 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
}
trap stop_server TERM INT
trap '' HUP PIPE

# TERM blocked (perl sigprocmask survives exec) and HUP ignored; see
# gameservers/vrising/start.sh for why both are needed under Wine.
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

cd "$SERVER_DIR"
# Wine block-buffers the console output on a pipe (nothing shows for minutes),
# so follow the server's own log file (SpaceEngineersDedicated_<time>.log, a
# new one per start) instead. The follower ignores TERM/HUP so the save lines
# still drain after a stop. The server never prints the password (the .cfg
# holds only its salted hash). The per-minute memory dumps are dropped.
LAUNCH_MARK=/tmp/se-launch
touch "$LAUNCH_MARK"
term_blocked wine "$EXE" -noconsole -ignorelastsession -path 'Z:\game\se-data' >/dev/null 2>&1 &
SERVER_PID=$!
(
  trap '' TERM INT HUP
  log=""
  for _ in $(seq 1 240); do
    log=$(find "$DATA" -maxdepth 1 -name 'SpaceEngineersDedicated_*.log' -newer "$LAUNCH_MARK" 2>/dev/null | head -n 1)
    [ -n "$log" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 0.5
  done
  [ -n "$log" ] || { echo "WARNING: no server log file appeared in $DATA" >&2; exit 0; }
  exec tail -n +1 -F --pid="$SERVER_PID" "$log" 2>/dev/null |
    sed -u -e 's/\r$//' -e '/ -> *MEMORY \(LEGEND\|VALUES\),/d' -e '/ -> *GC Memory: /d'
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Space Engineers exited with code $RC"
exit "$RC"
