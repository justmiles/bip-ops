#!/bin/bash
set -e

# Empyrion: Galactic Survival dedicated server (Windows only, Unity, run under
# distro Wine). Steam app 530870 (anonymous, Windows platform); the game is 383120.
#   EMPYRION_PORT     udp+tcp  game port (default 30000)
#   EMPYRION_PORT + 1 udp      Steam query (A2S); fixed offset, not configurable
#   EMPYRION_PORT + 3 tcp      playfield servers -> dedicated server (loopback only)
#   EMPYRION_PORT + 4 tcp      telnet console (this script only; never published)
# The game and query ports are advertised to the server list, so publish them
# with the same numbers outside.
#
# The server is EmpyrionDedicated.exe (the launcher EmpyrionLauncher.exe is not
# needed). It starts one EmpyrionPlayfieldServer.exe per loaded playfield (planet
# or space area) plus idle reserve ones, and stops them itself on exit.
#
# Settings: this script writes bipops-dedicated.yaml from EMPYRION_* variables at
# every start (passed with -dedicated; nothing secret goes on the command line)
# and patches the world rules into the save's gameoptions.yaml (gameoptions.pl).
# See README.md for which settings only count for a new world.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
export SteamAppId=383120

HERE=/gameservers/empyrion
SERVER_DIR=/game/DedicatedServer
EXE="$SERVER_DIR/EmpyrionDedicated.exe"
SCENARIOS=/game/Content/Scenarios
SAVES=/game/Saves
CONFIG=/game/bipops-dedicated.yaml
LOG_DIR=/game/Logs
LOG_FILE="$LOG_DIR/dedicated.log"

if [ ! -f "$EXE" ] || [ ! -f /game/PlayfieldServer/EmpyrionPlayfieldServer.exe ]; then
  echo "ERROR: the Empyrion server install in /game is incomplete" >&2
  exit 1
fi

int_setting() {
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^-?[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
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

choice_setting() {
  local name="$1" default="$2"
  shift 2
  local value="${!name:-$default}" c
  for c in "$@"; do
    if [ "${value,,}" == "${c,,}" ]; then
      echo "$c"
      return
    fi
  done
  echo "WARNING: $name='$value' is not one of: $*; using $default" >&2
  echo "$default"
}

# YAML single-quoted scalar: double any single quote, drop control characters.
yq_str() {
  local v
  v=$(printf '%s' "$1" | tr -d '\000-\037')
  printf "'%s'" "${v//\'/\'\'}"
}

EMPYRION_PORT="$(int_setting EMPYRION_PORT 30000 1024 65531)"
EMPYRION_MAX_PLAYERS="$(int_setting EMPYRION_MAX_PLAYERS 8 1 64)"
EMPYRION_PUBLIC="$(bool_setting EMPYRION_PUBLIC true)"
EMPYRION_SEED="$(int_setting EMPYRION_SEED 1011345 0 2147483647)"
EMPYRION_GAME_MODE="$(choice_setting EMPYRION_GAME_MODE Survival Survival Creative)"
EMPYRION_SERVER_NAME="${EMPYRION_SERVER_NAME:-BipOps Empyrion Server}"
EMPYRION_DESCRIPTION="${EMPYRION_DESCRIPTION:-}"
EMPYRION_DESCRIPTION="${EMPYRION_DESCRIPTION:0:127}"
export EMPYRION_PASSWORD="${EMPYRION_PASSWORD:-}"

# The world name is also its folder under Saves/Games: keep it to safe characters.
EMPYRION_WORLD_NAME="${EMPYRION_WORLD_NAME:-BipOpsWorld}"
if ! [[ "$EMPYRION_WORLD_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$ ]]; then
  echo "WARNING: EMPYRION_WORLD_NAME may only use letters, digits, '-' and '_' (got '$EMPYRION_WORLD_NAME'); using BipOpsWorld" >&2
  EMPYRION_WORLD_NAME=BipOpsWorld
fi
WORLD_DIR="$SAVES/Games/$EMPYRION_WORLD_NAME"

# Scenario: a folder that ships in Content/Scenarios (no Workshop scenarios).
EMPYRION_SCENARIO="${EMPYRION_SCENARIO:-Default Multiplayer}"
if [[ "$EMPYRION_SCENARIO" == */* ]] || [[ "$EMPYRION_SCENARIO" == .* ]] || [ ! -f "$SCENARIOS/$EMPYRION_SCENARIO/gameoptions.yaml" ]; then
  echo "WARNING: EMPYRION_SCENARIO='$EMPYRION_SCENARIO' does not ship with the server; using 'Default Multiplayer'" >&2
  EMPYRION_SCENARIO="Default Multiplayer"
fi

TELNET_PORT=$((EMPYRION_PORT + 4))
# A new random console password at every start. It is only written to the
# config file (mode 600) and used by this script; it is never logged.
TELNET_PWD=$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')
export TELNET_PWD

mkdir -p "$SAVES/Games" "$LOG_DIR"

# --- Wine prefix: created once and kept on the /game volume ----------------
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating the Wine prefix in $WINEPREFIX (first start only)..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# --- dedicated.yaml ---------------------------------------------------------
umask 077
cat >"$CONFIG.tmp" <<EOF
# Written by /gameservers/empyrion/start.sh at every start; edits are lost.
ServerConfig:
    Srv_Port: $EMPYRION_PORT
    Srv_Name: $(yq_str "$EMPYRION_SERVER_NAME")
    Srv_Description: $(yq_str "$EMPYRION_DESCRIPTION")
    Srv_MaxPlayers: $EMPYRION_MAX_PLAYERS
    Srv_Public: $EMPYRION_PUBLIC
    Srv_ReservePlayfields: 1
    Tel_Enabled: true
    Tel_Port: $TELNET_PORT
    Tel_Pwd: $(yq_str "$TELNET_PWD")
    EACActive: false
    SaveDirectory: Saves
    MaxAllowedSizeClass: 10
    AllowedBlueprints: All
    HeartbeatServer: 15
    TimeoutBootingPfServer: 120
EOF
if [ -n "$EMPYRION_PASSWORD" ]; then
  printf '    Srv_Password: %s\n' "$(yq_str "$EMPYRION_PASSWORD")" >>"$CONFIG.tmp"
fi
cat >>"$CONFIG.tmp" <<EOF
GameConfig:
    GameName: $EMPYRION_WORLD_NAME
    Mode: $EMPYRION_GAME_MODE
    Seed: $EMPYRION_SEED
    CustomScenario: $(yq_str "$EMPYRION_SCENARIO")
EOF
mv -f "$CONFIG.tmp" "$CONFIG"
umask 022

# --- World rules (gameoptions.yaml in the save) ------------------------------
# A new world copies the scenario's gameoptions.yaml at its first start; an
# existing world reads its own copy at every start. Stage the patched file for
# a new world too, so the rules count from the first start.
if [ -f "$WORLD_DIR/game.dat" ]; then
  echo "Loading world '$EMPYRION_WORLD_NAME'"
else
  echo "Creating world '$EMPYRION_WORLD_NAME' from scenario '$EMPYRION_SCENARIO' (mode $EMPYRION_GAME_MODE, seed $EMPYRION_SEED)"
  mkdir -p "$WORLD_DIR"
  cp -f "$SCENARIOS/$EMPYRION_SCENARIO/gameoptions.yaml" "$WORLD_DIR/gameoptions.yaml"
fi
perl "$HERE/gameoptions.pl" "$WORLD_DIR/gameoptions.yaml"

# --- Admins (adminconfig.yaml) -----------------------------------------------
# Add the SteamID64s from EMPYRION_ADMIN_STEAMIDS as Admin (permission 9).
# Entries already in the file (admins, moderators and bans set in game) are kept.
perl "$HERE/gameoptions.pl" --admins "$SAVES/adminconfig.yaml"

# Logs: the dedicated server log is followed below; playfield logs go to
# Logs/<build>/. Keep the previous dedicated log and a week of playfield logs.
[ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$LOG_DIR/dedicated.prev.log"
: >"$LOG_FILE"
find "$LOG_DIR" -mindepth 2 -name '*.log' -mtime +7 -delete 2>/dev/null || true

echo "Starting Empyrion ($(tr -d '\r\n' </game/BuildNumber.txt 2>/dev/null || echo unknown build)): world '$EMPYRION_WORLD_NAME', port $EMPYRION_PORT (query $((EMPYRION_PORT + 1))), up to $EMPYRION_MAX_PLAYERS players, password $([ -n "$EMPYRION_PASSWORD" ] && echo set || echo none)"

# --- Telnet console (loopback, this script only) -------------------------------
# console CMD...: log in and send each command; prints the replies.
console() {
  local c
  exec 7<>"/dev/tcp/127.0.0.1/$TELNET_PORT" || return 1
  printf '%s\r\n' "$TELNET_PWD" >&7
  for c in "$@"; do printf '%s\r\n' "$c" >&7; done
  timeout 5 cat <&7 2>/dev/null | tr -d '\r' || true
  exec 7>&- 7<&-
}

# --- Stop: saveandexit over the console --------------------------------------
# SIGTERM and SIGHUP would kill the server without a save; s6 and bip-stop-game
# send them to every process. So the server (and the playfield servers it
# starts, which inherit the mask) start with TERM blocked and HUP ignored, and
# this script's trap saves through the console instead. "saveandexit 0" saves
# every playfield and exits; it is refused while a playfield server is booting
# ("Cannot exit now ..."), so it is repeated until the server goes away.
SERVER_PID=""
server_pid() { pgrep -f '^Z:.game.DedicatedServer.EmpyrionDedicated\.exe' | head -n 1; }
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  echo "Stopping Empyrion: saving the world..."
  local game deadline reply start_line done=""
  game=$(server_pid)
  start_line=$(wc -l <"$LOG_FILE" 2>/dev/null || echo 0)
  deadline=$((SECONDS + ${EMPYRION_STOP_TIMEOUT:-22}))
  while [ -n "$game" ] && kill -0 "$game" 2>/dev/null && [ $SECONDS -lt $deadline ] && [ -z "$done" ]; do
    reply=$(console 'saveandexit 0' 2>/dev/null | grep -E 'exit|Exit' | tail -n 2)
    [ -n "$reply" ] && echo "console: $reply"
    for _ in $(seq 1 20); do
      kill -0 "$game" 2>/dev/null || break
      # The save is written and the playfield servers are down once the log
      # says "Done cleaning up"; the Unity process itself can then linger for
      # 20+ seconds before it exits, so stop waiting for it (JUST-391).
      if tail -n +"$((start_line + 1))" "$LOG_FILE" 2>/dev/null | grep -q 'Done cleaning up'; then
        done=1
        sleep 2
        break
      fi
      sleep 0.5
    done
  done
  [ -n "$done" ] && echo "Empyrion saved and shut down its playfields"
  if [ -z "$done" ] && [ -n "$game" ] && kill -0 "$game" 2>/dev/null; then
    echo "WARNING: the server did not exit after saveandexit; killing it" >&2
  fi
  cleanup
  sleep 1
  exit 0
}

# Wine's helpers, the playfield servers and the private Xvfb inherited the TERM
# block too; end them instead of waiting for s6's KILL. Nothing may outlive the
# dedicated server.
cleanup() {
  wineserver -k 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -f '^Z:.game.PlayfieldServer.' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
}
trap stop_server TERM INT
trap '' HUP PIPE

# TERM blocked (perl sigprocmask survives exec) and HUP ignored; see
# gameservers/vrising/start.sh for why both are needed under Wine.
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# The server needs a window driver even with -batchmode -nographics ("Failed to
# create batch mode window"). It gets a private Xvfb rather than the container's
# (usex: false): s6 stops svc-x11 before the save on stop would finish.
export DISPLAY=:98
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X98-lock
term_blocked Xvfb :98 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X98 ] && break
  sleep 0.2
done

# wineserver catches SIGTERM and shuts down at once, taking the server and its
# playfield servers with it, so a stop could kill the server before it took the
# "saveandexit" (JUST-391: one of two stops ended without a save). Run it with
# the noterm shim (TERM, HUP, INT and QUIT ignored); cleanup ends it with
# "wineserver -k".
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

cd "$SERVER_DIR"
term_blocked wine ./EmpyrionDedicated.exe -batchmode -nographics \
  -dedicated bipops-dedicated.yaml -logFile ../Logs/dedicated.log >/dev/null 2>&1 &
SERVER_PID=$!

# Wine block-buffers the console output, so follow the -logFile instead. The
# server prints neither the password nor the console password. Unity's
# shutdown memory statistics are dropped. The follower ignores TERM/HUP so
# the save lines still drain after a stop.
(
  trap '' TERM INT HUP
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null |
    /gameservers/_shared/mask-secrets EMPYRION_PASSWORD TELNET_PWD |
    sed -u -e 's/\r$//' -e '/^ *\(\[ALLOC_\|Peak \|Used Block\|Requested Block\|Large Block\|Current Block\)/d'
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Empyrion exited with code $RC"
exit "$RC"
