#!/bin/bash
set -e

# PixARK dedicated server (Windows only, UE4 on ARK's engine, run headless
# under distro Wine). Steam app 824360 (anonymous SteamCMD, Windows platform);
# the game is app 593600.
#   7777/udp  - game port (PIXARK_PORT); A2S advertises it as the join port
#   7778/udp  - always game port + 1; the server binds it (ARK's raw socket)
#   27015/udp - Steam query (PIXARK_QUERY_PORT), answers A2S
#   27018/tcp - cube port (PIXARK_CUBE_PORT): streams the voxel world to clients
#   27020/tcp - RCON (PIXARK_RCON_PORT), admin password login; stays inside the container
# The server advertises its ports to clients and to Steam, so the platform
# publishes each one with the same number inside and outside.
#
# Tested 2026-12-27 on v1.253 (JUST-114). The first start of a new world
# generates the terrain: about 1.5 minutes of engine start, then about 2 more
# minutes before the server registers with Steam and players can join.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend crashes in the container (a plugin segfaults
# and glibc aborts on "bit out of range 0 - FD_SETSIZE"), and the server then
# exits quietly while loading the map. The server only plays intro movies with
# it, so it is turned off along with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
unset DISPLAY

GAME_EXE=PixARKServer.exe
BIN_DIR=/game/ShooterGame/Binaries/Win64
SAVED=/game/ShooterGame/Saved
INI_DIR="$SAVED/Config/WindowsServer"
INI="$INI_DIR/GameUserSettings.ini"
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/ShooterGame.log"
ADMIN_FILE=/game/.pixark-admin-password

if [ ! -f "$BIN_DIR/$GAME_EXE" ]; then
  echo "ERROR: $BIN_DIR/$GAME_EXE is missing; the install did not complete" >&2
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
bool_ini() { case "${1,,}" in true|1|yes|on) echo True ;; *) echo False ;; esac; }

PORT="$(int_setting PIXARK_PORT 7777 1024 65534)"
QUERY_PORT="$(int_setting PIXARK_QUERY_PORT 27015 1024 65535)"
CUBE_PORT="$(int_setting PIXARK_CUBE_PORT 27018 1024 65535)"
RCON_PORT="$(int_setting PIXARK_RCON_PORT 27020 1024 65535)"
MAX_PLAYERS="$(int_setting PIXARK_MAX_PLAYERS 10 1 70)"
AUTOSAVE="$(int_setting PIXARK_AUTOSAVE_MINUTES 15 1 120)"
PVE="$(bool_ini "${PIXARK_PVE:-true}")"

# Maps: the voxel world and the sky islands. The map URL takes the exact name.
case "${PIXARK_MAP:-CubeWorld_Light}" in
  [Ss]ky*) MAP=SkyPiea_light ;; # the folder and A2S use this spelling
  [Cc]ube*) MAP=CubeWorld_Light ;;
  *)
    echo "WARNING: PIXARK_MAP='${PIXARK_MAP}' is not CubeWorld_Light or SkyPiea_light; using CubeWorld_Light" >&2
    MAP=CubeWorld_Light
    ;;
esac

# World name: the save folder under CubeServers/<map>/. A new name starts a new
# world; the old one stays on disk.
WORLD="${PIXARK_WORLD_NAME:-bipops}"
if ! [[ "$WORLD" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then
  echo "WARNING: PIXARK_WORLD_NAME='$WORLD' must be 1-32 letters, digits, '-' or '_'; using bipops" >&2
  WORLD=bipops
fi

# Seed: used only when the world is created (the world keeps it in World.ini).
SEED="${PIXARK_SEED:-}"
if [ -n "$SEED" ] && { ! [[ "$SEED" =~ ^[0-9]{1,10}$ ]] || [ "$SEED" -lt 1 ] || [ "$SEED" -gt 2147483647 ]; }; then
  echo "WARNING: PIXARK_SEED='$SEED' is not a number from 1 to 2147483647; using a random seed" >&2
  SEED=""
fi

# Session names with '?' would break the map URL, and line breaks the INI.
SESSION_NAME="${PIXARK_SESSION_NAME:-BipOps PixARK Server}"
SESSION_NAME="$(printf '%s' "$SESSION_NAME" | tr -d '?\r\n' | cut -c1-63)"
[ -z "${SESSION_NAME// /}" ] && SESSION_NAME="BipOps PixARK Server"

SERVER_PASSWORD="${PIXARK_SERVER_PASSWORD:-}"
if [[ "$SERVER_PASSWORD" == *[$'\r\n?']* ]]; then
  echo "WARNING: PIXARK_SERVER_PASSWORD has a line break or '?'; the server runs without a password" >&2
  SERVER_PASSWORD=""
fi

# The admin password unlocks admin commands in game ("enablecheats <password>")
# and the RCON login. If none is set, generate one and keep it on the game
# volume. svc-metrics reads it from $ADMIN_FILE (metrics.rcon.password_file).
ADMIN_PASSWORD="${PIXARK_ADMIN_PASSWORD:-}"
if [[ "$ADMIN_PASSWORD" == *[$'\r\n?']* ]]; then
  echo "WARNING: PIXARK_ADMIN_PASSWORD has a line break or '?'; using a generated password" >&2
  ADMIN_PASSWORD=""
fi
if [ -z "$ADMIN_PASSWORD" ]; then
  if [ ! -s "$ADMIN_FILE.generated" ]; then
    (umask 077; head -c 18 /dev/urandom | base64 | tr -d '/+=' > "$ADMIN_FILE.generated")
  fi
  ADMIN_PASSWORD="$(cat "$ADMIN_FILE.generated")"
  echo "PIXARK_ADMIN_PASSWORD is not set; using a generated admin password"
fi
(umask 077; printf '%s\n' "$ADMIN_PASSWORD" > "$ADMIN_FILE")
# The server logs the RCON password at every start; mask-secrets hides these.
export PIXARK_SERVER_PASSWORD="$SERVER_PASSWORD" PIXARK_ADMIN_PASSWORD="$ADMIN_PASSWORD"

# Merge managed keys into one INI section. The server rewrites
# GameUserSettings.ini at every start and keeps keys it does not know, so the
# file is edited in place, never re-rendered. Values travel through the
# environment so awk does not interpret escapes; keys are passed as names.
ini_merge() { # file section key...
  local file="$1" section="$2" tmp
  shift 2
  [ -f "$file" ] || : > "$file"
  tmp="$(mktemp "$(dirname "$file")/.ini.XXXXXX")"
  KEYS="$*" SECTION="$section" awk '
    function flush(   k) {
      for (k in want) if (!(k in done)) print k "=" want[k]
      flushed = 1
    }
    BEGIN {
      n = split(ENVIRON["KEYS"], keys, " ")
      for (i = 1; i <= n; i++) want[keys[i]] = ENVIRON["K_" keys[i]]
    }
    { sub(/\r$/, "") }
    $0 == ENVIRON["SECTION"] { insec = 1; seen = 1; print; next }
    /^\[/ { if (insec && !flushed) flush(); insec = 0; print; next }
    insec {
      k = $0; sub(/=.*/, "", k)
      if (k in want) { if (!(k in done)) { print k "=" want[k]; done[k] = 1 }; next }
      if ($0 == "" && !flushed) flush()
    }
    { print }
    END {
      if (!seen) print ENVIRON["SECTION"]
      if (!seen || (insec && !flushed)) flush()
    }
  ' "$file" > "$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$file"
}

mkdir -p "$INI_DIR" "$LOG_DIR"
K_SessionName="$SESSION_NAME" ini_merge "$INI" '[SessionSettings]' SessionName
# Passwords live only in the INI: the server logs its full command line.
# MaxPlayers in the INI is ignored (A2S showed the default 70), so it goes on
# the command line.
K_ServerPassword="$SERVER_PASSWORD" \
K_ServerAdminPassword="$ADMIN_PASSWORD" \
K_RCONEnabled=True \
K_RCONPort="$RCON_PORT" \
K_ServerPVE="$PVE" \
K_AutoSavePeriodMinutes="$AUTOSAVE.000000" \
  ini_merge "$INI" '[ServerSettings]' ServerPassword ServerAdminPassword RCONEnabled RCONPort \
    ServerPVE AutoSavePeriodMinutes

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm
# shim so the game can still save on stop; cleanup kills it after the game exits.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

# The server renames ShooterGame.log to ShooterGame-backup-<time>.log at every
# start; keep the last three (each holds a full run of the noisy log).
ls -1t "$LOG_DIR"/ShooterGame-backup-*.log 2>/dev/null | tail -n +4 | while read -r old; do rm -f "$old"; done

world_dir="$SAVED/CubeServers/$MAP/$WORLD"
if [ -f "$world_dir/World.ini" ]; then
  world_state="existing world '$WORLD' (seed $(sed -n 's/^ServerSeed=//p' "$world_dir/World.ini" | head -1))"
else
  world_state="new world '$WORLD' (seed ${SEED:-random}); generating the terrain takes a few minutes"
fi
echo "Starting PixARK: map=$MAP $world_state port=$PORT/udp (+1) query=$QUERY_PORT/udp cube=$CUBE_PORT/tcp max_players=$MAX_PLAYERS pve=$PVE autosave=${AUTOSAVE}min password=$([ -n "$SERVER_PASSWORD" ] && echo set || echo none)"

ARGS=(
  "$MAP?listen?Port=$PORT?QueryPort=$QUERY_PORT?MaxPlayers=$MAX_PLAYERS"
  -server
  -game
  -log
  -NoBattlEye
  -nosteamclient
  -NoHangDetection
  -FORCELOGFLUSH
  -CULTUREFORCOOKING=en
  "-CubePort=$CUBE_PORT"
  "-cubeworld=$WORLD"
)
[ -n "$SEED" ] && ARGS+=("-Seed=$SEED")

# Stop: Wine turns SIGINT into a console Ctrl+C, and the server answers it with
# a world save and a clean exit (about 1 s: "Log file closed"). SIGTERM and
# SIGHUP would kill it without a save, and s6 and bip-stop-game send them to
# every process, so the server starts with TERM blocked and HUP ignored and
# this script's trap saves over RCON first, then sends Ctrl+C to the game.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  echo "Stopping PixARK: saving the world..."
  # Bounded to fit S6_KILL_GRACETIME (10 s): RCON 3 s + exit 5 s + 1 s.
  timeout 3 svc-metrics rcon saveworld 2>&1 | tr -d '\r' | grep -v '^ *$' || echo "RCON save failed; Ctrl+C saves too"
  local game
  game=$(pgrep -f '^Z:.game.ShooterGame.Binaries.Win64.PixARKServer\.exe' || true)
  echo "Sending Ctrl+C to the server (pid ${game:-none})"
  [ -n "$game" ] && kill -INT $game 2>/dev/null
  # The game saves, closes its log ("Log file closed") and exits within about
  # 1 s. Wait up to 5 s for the exit, then end Wine.
  for _ in $(seq 1 20); do
    [ -n "$game" ] && kill -0 $game 2>/dev/null || break
    sleep 0.25
  done
  grep -h 'Log file closed' "$LOG" 2>/dev/null | tail -1
  cleanup
  sleep 1
  exit 0
}
cleanup() {
  # "wineserver -k" waits about 15 s for Wine's helper services (services.exe,
  # winedevice.exe, ...) to exit, which pushed stops to 27-30 s. The game has
  # exited (or crashed) by now, so kill what is left of Wine at once.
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

# Lines repeated many times a second or per block type, with no news in them.
NOISE='CheckSaveLayer|not find type|bLoadedDynamicMap|overflows Steam SetGameTags|GenerateAllGroup|DB_LoadAllChunkData|LogCollisionProfile|Skipping Unknown console variable|Found in ini file|LogWmfMedia'

# The game writes the same text to stdout (no timestamps) and to the log file.
# stdout (with Wine's own errors) goes to its own file without the noise, the
# log file to this script's output (s6-log, Loki, svc-metrics).
cd "$BIN_DIR"
term_blocked wine "$GAME_EXE" "${ARGS[@]}" \
  > >(trap '' TERM INT HUP; exec grep --line-buffered -v -E "$NOISE" >"$LOG_DIR/wine-stdout.log") 2>&1 &
SERVER_PID=$!
cd /game

(
  trap '' TERM INT HUP
  # Wait for this run's log file: the server moves the old one aside first.
  for _ in $(seq 1 120); do
    [ -f "$LOG" ] && [ "$LOG" -nt "$ADMIN_FILE" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.5
  done
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
) | /gameservers/_shared/mask-secrets PIXARK_SERVER_PASSWORD PIXARK_ADMIN_PASSWORD |
  (trap '' TERM INT HUP; exec grep --line-buffered -v -E "$NOISE") &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "PixARK exited with code $RC"
exit "$RC"
