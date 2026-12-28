#!/bin/bash
set -e

# Night of the Dead dedicated server (Windows only, UE5, run under distro
# Wine). Steam app 1420710 (anonymous SteamCMD, Windows platform); the game is
# app 1377380.
#   7777/udp  - game port (NOTD_PORT). The server lists itself with Epic Online
#               Services (EOS) under the container's public IP and this port.
#   27015/udp - Steam query port (NOTD_QUERY_PORT). The Steam game server API
#               binds it, but it never answers A2S (the server lists through EOS).
# The platform publishes both with the same number inside and outside.
#
# Tested 2026-12-28 on build 20201504 (EOS product version v.1.2.0.0, JUST-108).
# A start takes about 20 s from launch to "Start Session Complete" on a warm
# disk; the first start also creates the Wine prefix.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=1377380

GAME_EXE=LFServer-Win64-Shipping.exe
GAME_BIN=/game/LF/Binaries/Win64/$GAME_EXE
SAVED=/game/LF/Saved
CONFIG_DIR="$SAVED/Config"
SETTINGS="$CONFIG_DIR/ServerSettings.ini"
STOCK_SETTINGS=/game/ServerSettings.ini
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/LF.log"
ADMIN_FILE=/game/.notd-admin-password

if [ ! -f "$GAME_BIN" ] || [ ! -f "$STOCK_SETTINGS" ]; then
  echo "ERROR: $GAME_BIN or $STOCK_SETTINGS is missing; the install did not complete" >&2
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
# The INI switches are 0/1. on_off prints 1 for a true setting; off_on the reverse
# (for the game's "No..." keys).
is_true() { case "${1,,}" in true|1|yes|on) return 0 ;; *) return 1 ;; esac; }
on_off() { if is_true "$1"; then echo 1; else echo 0; fi; }
off_on() { if is_true "$1"; then echo 0; else echo 1; fi; }
one_line() { printf '%s' "$1" | tr -d '\r\n'; }

PORT="$(int_setting NOTD_PORT 7777 1024 65535)"
QUERY_PORT="$(int_setting NOTD_QUERY_PORT 27015 1024 65535)"
MAX_PLAYERS="$(int_setting NOTD_MAX_PLAYERS 16 1 16)"
# Autosave interval in in-game hours; one in-game hour is 5 real minutes.
AUTOSAVE_HOURS="$(int_setting NOTD_AUTOSAVE_HOURS 1 1 24)"

case "${NOTD_MAX_WAVE_ZOMBIES:-200}" in
  50|100|200|400|800|2000) MAX_WAVE_ZOMBIES="${NOTD_MAX_WAVE_ZOMBIES:-200}" ;;
  *)
    echo "WARNING: NOTD_MAX_WAVE_ZOMBIES='${NOTD_MAX_WAVE_ZOMBIES}' is not 50, 100, 200, 400, 800 or 2000; using 200" >&2
    MAX_WAVE_ZOMBIES=200
    ;;
esac

SERVER_NAME="$(one_line "${NOTD_SERVER_NAME:-BipOps Night of the Dead}" | cut -c1-63)"
[ -z "${SERVER_NAME// /}" ] && SERVER_NAME="BipOps Night of the Dead"

# World (save) name: the folder under Saved/SaveGames. A new name starts a new
# world; the old one stays on disk.
WORLD="${NOTD_WORLD_NAME:-bipops}"
if ! [[ "$WORLD" =~ ^[A-Za-z0-9_-]{1,32}$ ]]; then
  echo "WARNING: NOTD_WORLD_NAME='$WORLD' must be 1-32 letters, digits, '-' or '_'; using bipops" >&2
  WORLD=bipops
fi

SERVER_PASSWORD="$(one_line "${NOTD_SERVER_PASSWORD:-}")"

# The stock file's admin password is a public placeholder, so a blank setting
# gets a random password kept on the game volume.
ADMIN_PASSWORD="$(one_line "${NOTD_ADMIN_PASSWORD:-}")"
if [ -z "$ADMIN_PASSWORD" ]; then
  if [ ! -s "$ADMIN_FILE.generated" ]; then
    (umask 077; head -c 18 /dev/urandom | base64 | tr -d '/+=' > "$ADMIN_FILE.generated")
  fi
  ADMIN_PASSWORD="$(cat "$ADMIN_FILE.generated")"
  echo "NOTD_ADMIN_PASSWORD is not set; using a generated admin password"
fi
# Passwords stay out of the command line and the server does not log them;
# mask-secrets below covers any echo anyway.
export NOTD_SERVER_PASSWORD="$SERVER_PASSWORD" NOTD_ADMIN_PASSWORD="$ADMIN_PASSWORD"

# ServerSettings.ini: start from the stock file the install ships (the game's
# StartServer.bat copies it over Saved/Config at every start too) and set the
# managed keys. Keys are unique across the file, so the section does not
# matter. Values travel through the environment so awk does not interpret
# escapes. A key the stock file no longer has is reported, not added.
set_keys() { # file key...
  local file="$1" tmp
  shift
  tmp="$(mktemp "$(dirname "$file")/.ini.XXXXXX")"
  KEYS="$*" awk '
    BEGIN { n = split(ENVIRON["KEYS"], keys, " "); for (i = 1; i <= n; i++) want[keys[i]] = ENVIRON["K_" keys[i]] }
    { sub(/\r$/, "") }
    /^[A-Za-z]+=/ {
      k = $0; sub(/=.*/, "", k)
      if (k in want) { print k "=" want[k]; done[k] = 1; next }
    }
    { print }
    END { for (k in want) if (!(k in done)) print "WARNING: ServerSettings.ini has no key " k > "/dev/stderr" }
  ' "$STOCK_SETTINGS" > "$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$file"
}

mkdir -p "$CONFIG_DIR" "$LOG_DIR"
K_ServerName="$SERVER_NAME" \
K_Password="$SERVER_PASSWORD" \
K_MaxPlayers="$MAX_PLAYERS" \
K_IngameAdminPassword="$ADMIN_PASSWORD" \
K_DefaultMessageOfTheDay="" \
K_SaveName="$WORLD" \
K_SaveIntervalHour="$AUTOSAVE_HOURS" \
K_NoWave="$(off_on "${NOTD_WAVES:-true}")" \
K_MaxWaveSpawnCount="$MAX_WAVE_ZOMBIES" \
K_NoTeamKill="$(off_on "${NOTD_FRIENDLY_FIRE:-false}")" \
K_NoZombieRespawn="$(off_on "${NOTD_ZOMBIE_RESPAWN:-true}")" \
K_DropItemsOnExit="$(on_off "${NOTD_DROP_ITEMS_ON_EXIT:-false}")" \
K_UsePlayerBuildingCorrode="$(on_off "${NOTD_BUILDING_DECAY:-false}")" \
  set_keys "$SETTINGS" ServerName Password MaxPlayers IngameAdminPassword DefaultMessageOfTheDay \
    SaveName SaveIntervalHour NoWave MaxWaveSpawnCount NoTeamKill NoZombieRespawn DropItemsOnExit \
    UsePlayerBuildingCorrode

# The Steam game server API looks for steamclient64.dll (and the tier0/vstdlib
# it loads) next to the server exe; the install ships them only in /game, so
# without these copies it logs "Steam Dedicated Server API failed to
# initialize". It reads the app id from SteamAppId (set above).
for dll in steamclient64.dll tier0_s64.dll vstdlib_s64.dll; do
  if [ -f "/game/$dll" ] && ! cmp -s "/game/$dll" "/game/LF/Binaries/Win64/$dll"; then
    cp -f "/game/$dll" "/game/LF/Binaries/Win64/$dll"
  fi
done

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

# Keep the last five logs of earlier runs (the server names them LF-backup-*).
ls -1t "$LOG_DIR"/LF-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
touch "$LOG_DIR/.launch"

world_dir="$SAVED/SaveGames/$WORLD"
if [ -d "$world_dir" ] && [ -n "$(ls -A "$world_dir" 2>/dev/null)" ]; then
  world_state="existing world '$WORLD'"
else
  world_state="new world '$WORLD' (the first save is written once players are in it)"
fi
echo "Starting Night of the Dead: $world_state port=$PORT/udp query=$QUERY_PORT/udp max_players=$MAX_PLAYERS autosave=${AUTOSAVE_HOURS}h (in game, $((AUTOSAVE_HOURS * 5)) min) waves=$(on_off "${NOTD_WAVES:-true}") max_wave_zombies=$MAX_WAVE_ZOMBIES friendly_fire=$(on_off "${NOTD_FRIENDLY_FIRE:-false}") password=$([ -n "$SERVER_PASSWORD" ] && echo set || echo none)"

# Stop: SIGINT reaches the server as a console Ctrl+C only when it has a real
# console, and Wine creates one only with a display. The server then logs
# "Engine exit requested (reason: ConsoleCtrl RequestExit)", tears the world
# down and closes its log in about 2 s. Without a console the same SIGINT
# kills it on the spot. SIGTERM and SIGHUP would kill it too, and s6 and
# bip-stop-game send them to every process, so the server (and its Xvfb)
# start with TERM blocked and HUP ignored, and this script's trap sends the
# Ctrl+C. The console ignores typed commands (a shipping build), so there is
# no console save command.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game=$(pgrep -f '^Z:.game.LF.Binaries.Win64.LFServer-Win64-Shipping\.exe' || true)
  echo "Stopping Night of the Dead: sending Ctrl+C to the server (pid ${game:-none})"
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

# stdout is block-buffered and repeats the log file, so it is dropped; the log
# file goes to this script's output (s6-log, Loki, svc-metrics) without its CRs.
term_blocked wine "$GAME_BIN" '?listen' -log "-Port=$PORT" "-QueryPort=$QUERY_PORT" >/dev/null 2>&1 &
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
) | /gameservers/_shared/mask-secrets NOTD_SERVER_PASSWORD NOTD_ADMIN_PASSWORD |
  (trap '' TERM INT HUP; exec sed -u 's/\r$//') &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Night of the Dead exited with code $RC"
exit "$RC"
