#!/bin/bash
set -e

# Myth of Empires dedicated server, native Linux build. Steam app 1794810
# (anonymous SteamCMD; the app lists only Windows, but its depot ships a full
# Linux server in LinuxPrivateServer/, see .bip-ops.yaml); the game is app
# 1371580. Unreal Engine 4.27.
#   11888/udp - game port (MOE_PORT), advertised in the Steam server list
#   12888/udp - Steam query port (MOE_QUERY_PORT, A2S)
#   13888/tcp - remote console ("shutdown service", MOE_RCON_PORT); bound to
#               127.0.0.1 with a random key per launch, never published
# The server advertises both UDP ports as configured, so the platform publishes
# them with the same number inside and outside. Five-digit ports work.
#
# Tested 2026-12-28 on build 27622012 (GameVersion STEAM_Server_1_130_0,
# JUST-65). A start takes about 70 s from launch to the ready line on a warm
# disk; the server uses about 13 GB of memory with nobody on.

ulimit -c 0
cd /game

ROOT=/game/LinuxPrivateServer
GAME_BIN=$ROOT/MOE/Binaries/Linux/MOEServer
SAVED=$ROOT/MOE/Saved
LOG_DIR=$SAVED/Logs
LOG=$LOG_DIR/MOE.log
SAVE_DIR=$SAVED/SaveGames
RCON_SECRET_FILE=/home/bipops/.bipops-moe-rcon

if [ ! -x "$GAME_BIN" ] || [ ! -f "$ROOT/MOE/Content/Paks/pakchunk14_Maps-LinuxServer.pak" ]; then
  echo "ERROR: $GAME_BIN or the map pak is missing; the install did not complete" >&2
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
is_true() { case "${1,,}" in true|1|yes|on) return 0 ;; *) return 1 ;; esac; }
# One line of text without quotes or backslashes (UE splits its command line
# on quotes), cut to a length.
cmd_text() { printf '%s' "$1" | tr -d '\r\n"\\' | cut -c1-"$2"; }

PORT="$(int_setting MOE_PORT 11888 1024 65535)"
QUERY_PORT="$(int_setting MOE_QUERY_PORT 12888 1024 65535)"
RCON_PORT="$(int_setting MOE_RCON_PORT 13888 1024 65535)"
if [ "$RCON_PORT" = "$PORT" ] || [ "$RCON_PORT" = "$QUERY_PORT" ]; then
  RCON_PORT=$((PORT == 13889 || QUERY_PORT == 13889 ? 13890 : 13889))
fi
export MOE_RCON_PORT="$RCON_PORT"
MAX_PLAYERS="$(int_setting MOE_MAX_PLAYERS 50 1 150)"
DIFFICULTY="$(int_setting MOE_DIFFICULTY 1 1 10)"
SAVE_MINUTES="$(int_setting MOE_SAVE_INTERVAL_MINUTES 5 1 60)"
# The world file is <map>_<ServerId>.sav2: a new id starts a new world, so it
# stays fixed for the life of a server.
SERVER_ID="$(int_setting MOE_SERVER_ID 100 1 99999)"

case "${MOE_MAP:-central}" in
  central|LargeTerrain_Central_Main) MAP=LargeTerrain_Central_Main ;;
  eastern|LargeTerrain_Central2_Main) MAP=LargeTerrain_Central2_Main ;;
  *)
    echo "WARNING: MOE_MAP='${MOE_MAP}' is not central or eastern; using central" >&2
    MAP=LargeTerrain_Central_Main
    ;;
esac

# -GameServerPVPType: 0 = PvP, 1 = PvE.
if is_true "${MOE_PVP:-false}"; then PVP_TYPE=0; else PVP_TYPE=1; fi

SERVER_NAME="$(cmd_text "${MOE_SERVER_NAME:-BipOps Myth of Empires}" 63)"
[ -z "${SERVER_NAME// /}" ] && SERVER_NAME="BipOps Myth of Empires"
SERVER_PASSWORD="$(cmd_text "${MOE_SERVER_PASSWORD:-}" 32)"
# Admins: SteamID64 values, separated by commas, semicolons or spaces.
ADMINS="$(printf '%s' "${MOE_ADMINS:-}" | tr ',; ' '\n\n\n' | grep -E '^[0-9]{17}$' | paste -sd';' || true)"

# Remote console key: random per launch. The server logs it at start
# ("Remote Console Server Initianlized, Port : N, Password : <key>") and in
# its command line; mask-secrets below hides it. svc-metrics reads the file.
MOE_RCON_KEY="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
(umask 077; printf '%s\n' "$MOE_RCON_KEY" > "$RCON_SECRET_FILE")
export MOE_RCON_KEY MOE_SERVER_PASSWORD="$SERVER_PASSWORD"

ARGS=(MOE "$MAP" -game -server -DataLocalFile -log -LOCALLOGTIMES -PrivateServer
  -MultiHome=0.0.0.0 "-Port=$PORT" "-QueryPort=$QUERY_PORT"
  "-SteamServerName=$SERVER_NAME" "-SessionName=$SERVER_NAME"
  "-GameServerPVPType=$PVP_TYPE" "-MaxPlayers=$MAX_PLAYERS" "-MapDifficultyRate=$DIFFICULTY"
  "-ServerId=$SERVER_ID" -ClusterId=1 "-SaveGameIntervalMinute=$SAVE_MINUTES"
  -bStartShutDownServiceInPrivateServer=true -ShutDownServiceIP=127.0.0.1
  "-ShutDownServicePort=$RCON_PORT" "-ShutDownServiceKey=$MOE_RCON_KEY")
[ -n "$SERVER_PASSWORD" ] && ARGS+=("-PrivateServerPassword=$SERVER_PASSWORD")
[ -n "$ADMINS" ] && ARGS+=("-ServerAdminAccounts=$ADMINS")

mkdir -p "$SAVE_DIR" "$LOG_DIR"
# The server renames the previous log to MOE-backup-<date>.log; keep five.
ls -1t "$LOG_DIR"/MOE-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
touch "$LOG_DIR/.launch"

world="$SAVE_DIR/World/${MAP}_${SERVER_ID}.sav2"
if [ -f "$world" ]; then world_state="existing world ($(stat -c %s "$world") bytes)"; else world_state="new world"; fi
echo "Starting Myth of Empires: $world_state map=$MAP server_id=$SERVER_ID port=$PORT/udp query=$QUERY_PORT/udp max_players=$MAX_PLAYERS pvp=$([ "$PVP_TYPE" = 0 ] && echo on || echo off) difficulty=$DIFFICULTY autosave=${SAVE_MINUTES}min password=$([ -n "$SERVER_PASSWORD" ] && echo set || echo none) admins=$(printf '%s' "$ADMINS" | tr ';' '\n' | grep -c . || true)"

# Stop: SIGTERM makes the server tear down in ~13 s WITHOUT saving. The console
# command SaveWorld saves in well under a second (written to a temp file and
# renamed). s6 and bip-stop-game TERM every bipops process, so the server
# starts with TERM, INT and HUP blocked (UE replaces an inherited "ignore");
# this script saves over the console, waits for the save line, then ends it.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local before
  before="$(grep -c 'OnSaveLevelData, save succeed' "$LOG" 2>/dev/null)"
  echo "Stopping Myth of Empires: saving the world (SaveWorld)"
  if svc-metrics rcon SaveWorld >/dev/null; then
    # Bounded to fit S6_KILL_GRACETIME (10 s): wait up to 7 s for the save.
    for _ in $(seq 1 28); do
      [ "$(grep -c 'OnSaveLevelData, save succeed' "$LOG" 2>/dev/null)" -gt "${before:-0}" ] && { echo "World saved"; break; }
      sleep 0.25
    done
  else
    echo "WARNING: SaveWorld over the console failed; the last autosave stays" >&2
  fi
  [ -n "$SERVER_PID" ] && kill -KILL "$SERVER_PID" 2>/dev/null
  sleep 0.5
  exit 0
}
trap stop_server TERM INT
trap '' HUP PIPE

# stdout repeats the log file and is block-buffered, so it is dropped; the log
# file goes to this script's output (s6-log, Loki, svc-metrics) with the key
# and password masked and the per-thread save lines dropped.
perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT, SIGHUP)) or die "sigprocmask: $!"; chdir shift or die "chdir: $!"; exec @ARGV or die "exec: $!"' \
  "$ROOT" "$GAME_BIN" "${ARGS[@]}" >/dev/null 2>&1 &
SERVER_PID=$!

(
  trap '' TERM INT HUP
  # Wait for this run's log file: the server moves the old one aside first.
  for _ in $(seq 1 240); do
    [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.5
  done
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
) | /gameservers/_shared/mask-secrets MOE_RCON_KEY MOE_SERVER_PASSWORD |
  (trap '' TERM INT HUP; exec grep --line-buffered -v 'LogSaveSystem: SerializeObjectTask') &

set +e
wait "$SERVER_PID"
RC=$?
set -e
echo "Myth of Empires exited with code $RC"
exit "$RC"
