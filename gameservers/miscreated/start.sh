#!/bin/bash
set -e

# Miscreated dedicated server (Windows only, CryEngine, run under GE-Proton's
# Wine). Steam app 302200 (anonymous SteamCMD, Windows platform, ~4.3 GB); the
# game is app 299740. All ports follow the game port (MISCREATED_PORT):
#   port     udp  game (clients join here; advertised in the Steam list)
#   port+2   udp  Steam query (A2S, server list)
#   port+3   udp  VoIP plugin (in-game voice)
#   port+4   tcp  remote console (HTTP XML-RPC); stays inside the container
# The server logs "steam port" port+1 but binds nothing there. The platform
# publishes port, +2 and +3 with the same numbers inside and outside.
#
# Tested 2026-12-28 on version 1.0.1.2043 (build 24440351, JUST-111).

ulimit -c 0
cd /game

GE_DIR="/opt/${GE_PROTON_VERSION:-GE-Proton9-27}/files"
WINE64="$GE_DIR/bin/wine64"
WINESERVER="$GE_DIR/bin/wineserver"
export PATH="$GE_DIR/bin:$PATH"
export LD_LIBRARY_PATH="$GE_DIR/lib64:$GE_DIR/lib:${LD_LIBRARY_PATH:-}"
export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# lsteamclient: GE-Proton's Steam shim needs a Steam client; the server uses its
# own steamclient64.dll. GStreamer, .NET and the HTML engine are not needed.
export WINEDLLOVERRIDES="lsteamclient=d;winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=299740

GAME_EXE=MiscreatedServer.exe
GAME_BIN=/game/Bin64_dedicated/$GAME_EXE
LOG=/game/server.log
DB=/game/miscreated.db
HOSTING_CFG=/game/hosting.cfg
SAVE_DIR=/game/bipops-save            # backupdir: verified copies of the world
SAVE_SUM=/game/.bipops-save.sum       # checksum of the copy this script wrote last
CONSOLE_PW_FILE=/game/.miscreated-console-password

if [ ! -f "$GAME_BIN" ] || [ ! -f /game/GameSDK/Levels/islands/level.pak ]; then
  echo "ERROR: $GAME_BIN or the islands level is missing; the install did not complete" >&2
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
# num_setting name default min max: a decimal number (up to 3 decimals) in range.
num_setting() {
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+(\.[0-9]{1,3})?$ ]] || ! awk -v v="$value" -v a="$min" -v b="$max" 'BEGIN { exit !(v >= a && v <= b) }'; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$value"
}
is_true() { case "${1,,}" in true|1|yes|on) return 0 ;; *) return 1 ;; esac; }
on_off() { if is_true "$1"; then echo 1; else echo 0; fi; }
# cfg_text: one line, no double quotes or backslashes (hosting.cfg has no escapes).
cfg_text() { printf '%s' "$1" | tr -d '\r\n"\\' | cut -c1-"$2"; }
# scaled default factor: a default rate times a multiplier, 6 decimals.
scaled() { awk -v d="$1" -v f="$2" 'BEGIN { printf "%.6f", d * f }'; }

PORT="$(int_setting MISCREATED_PORT 64090 1024 65530)"
QUERY_PORT=$((PORT + 2))
if [ -n "${MISCREATED_QUERY_PORT:-}" ] && [ "$MISCREATED_QUERY_PORT" != "$QUERY_PORT" ]; then
  echo "WARNING: MISCREATED_QUERY_PORT=$MISCREATED_QUERY_PORT, but the server always uses game port + 2 ($QUERY_PORT)" >&2
fi
MAX_PLAYERS="$(int_setting MISCREATED_MAX_PLAYERS 50 1 100)"
[ "$MAX_PLAYERS" = 0 ] && MAX_PLAYERS=50

SERVER_NAME="$(cfg_text "${MISCREATED_SERVER_NAME:-BipOps Miscreated}" 63)"
[ -z "${SERVER_NAME// /}" ] && SERVER_NAME="BipOps Miscreated"
SERVER_PASSWORD="$(cfg_text "${MISCREATED_SERVER_PASSWORD:-}" 64)"

case "${MISCREATED_BASES:-1}" in 0|1) BASES="${MISCREATED_BASES:-1}" ;; *) echo "WARNING: MISCREATED_BASES must be 0 or 1; using 1" >&2; BASES=1 ;; esac
case "${MISCREATED_CAMERA:-0}" in 0|1|2) CAMERA="${MISCREATED_CAMERA:-0}" ;; *) echo "WARNING: MISCREATED_CAMERA must be 0, 1 or 2; using 0" >&2; CAMERA=0 ;; esac
DAY_SPEED="$(num_setting MISCREATED_DAY_SPEED 1 0.1 20)"
NIGHT_SPEED="$(num_setting MISCREATED_NIGHT_SPEED 4 0.1 20)"
AI_PERCENT="$(int_setting MISCREATED_AI_PERCENT 33 0 90)"
AI_MULTIPLIER="$(int_setting MISCREATED_AI_MULTIPLIER 1 1 5)"
LOOT_PERCENT="$(int_setting MISCREATED_LOOT_PERCENT 20 0 90)"
HUNGER="$(num_setting MISCREATED_HUNGER_THIRST_SPEED 1 0 5)"
CRAFTING="$(num_setting MISCREATED_CRAFTING_SPEED 1 0.1 10)"
STAMINA="$(on_off "${MISCREATED_INFINITE_STAMINA:-false}")"
PING_LIMIT="$(int_setting MISCREATED_PING_LIMIT 1000 0 5000)"
RESTART_HOURS="$(int_setting MISCREATED_RESTART_HOURS 24 1 24)"

# Remote console: it accepts an EMPTY password, so every launch gets a random
# one. The console port stays inside the container; the file is for local tools.
CONSOLE_PASSWORD="$(head -c 24 /dev/urandom | base64 | tr -d '/+=' | cut -c1-24)"
(umask 077; printf '%s\n' "$CONSOLE_PASSWORD" > "$CONSOLE_PW_FILE")
export MISCREATED_CONSOLE_PASSWORD="$CONSOLE_PASSWORD" MISCREATED_SERVER_PASSWORD="$SERVER_PASSWORD"

# hosting.cfg is read at boot (the server's own settings file; system.cfg and
# dedicated.cfg stay stock). Each value was read back over the remote console.
# sv_motd and wm_disable are left out: this build ignores both, from hosting.cfg
# and from the console (they read back empty / 0).
write_hosting_cfg() {
  local tmp
  tmp="$(mktemp /game/.hosting.cfg.XXXXXX)"
  {
    echo "-- Written by bip-ops start.sh at every start; edits are replaced."
    echo "sv_servername=\"$SERVER_NAME\""
    echo "sv_password=\"$SERVER_PASSWORD\""
    echo "http_password=\"$CONSOLE_PASSWORD\""
    echo "sv_maxuptime=$RESTART_HOURS"
    echo "g_pinglimit=$PING_LIMIT"
    echo "g_gameRules_bases=$BASES"
    echo "g_gameRules_Camera=$CAMERA"
    echo "wm_timeScale=$DAY_SPEED"
    echo "wm_timeScaleNight=$NIGHT_SPEED"
    echo "asm_percent=$AI_PERCENT"
    echo "asm_maxMultiplier=$AI_MULTIPLIER"
    echo "ism_percent=$LOOT_PERCENT"
    echo "g_playerFoodDecay=$(scaled 0.2777 "$HUNGER")"
    echo "g_playerFoodDecaySprinting=$(scaled 0.34722 "$HUNGER")"
    echo "g_playerWaterDecay=$(scaled 0.4861 "$HUNGER")"
    echo "g_playerWaterDecaySprinting=$(scaled 0.607638 "$HUNGER")"
    echo "g_craftingSpeedMultiplier=$CRAFTING"
    echo "g_playerInfiniteStamina=$STAMINA"
  } > "$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$HOSTING_CFG"
}

# --- World copies -------------------------------------------------------------
# The world is one SQLite file. The backup copies backupdir while the server
# runs, and a file copied mid-write can be damaged. SQLite under Linux cannot see
# Wine's file locks, so the live file is never opened from here either (a
# Linux reader could even "recover" a journal the server is still writing).
# Instead this script copies the database and its journal into a temporary
# folder, keeps the copy only when neither file changed while it was copied,
# lets SQLite open the copy (rolling back an unfinished transaction in the
# copied journal, as after a crash) and keeps it only if integrity_check
# passes. The verified copy goes to $SAVE_DIR, the backupdir.
SAVE_CHECK=/gameservers/miscreated/save-check.py
stat_pair() { stat -c '%s %Y %Z %i' "$DB" "$DB-journal" 2>/dev/null | tr '\n' ' '; }
copy_world() { # [quiet]
  [ -f "$DB" ] || return 0
  local tmp before after
  mkdir -p "$SAVE_DIR"
  for _ in 1 2 3 4 5; do
    tmp="$(mktemp -d /game/.save-copy.XXXXXX)"
    before="$(stat_pair)"
    cp -p "$DB" "$tmp/miscreated.db"
    [ -f "$DB-journal" ] && cp -p "$DB-journal" "$tmp/miscreated.db-journal"
    after="$(stat_pair)"
    if [ "$before" = "$after" ] && python3 -I "$SAVE_CHECK" "$tmp/miscreated.db"; then
      rm -f "$tmp/miscreated.db-journal"
      mv -f "$tmp/miscreated.db" "$SAVE_DIR/miscreated.db"
      rm -rf "$tmp"
      md5sum "$SAVE_DIR/miscreated.db" | cut -d' ' -f1 > "$SAVE_SUM"
      [ "${1:-}" = quiet ] || echo "World copy saved to $SAVE_DIR ($(stat -c %s "$SAVE_DIR/miscreated.db") bytes)"
      return 0
    fi
    rm -rf "$tmp"
    sleep 0.5
  done
  echo "WARNING: no consistent world copy after 5 tries; the last good copy stays" >&2
  return 0
}

# A restore (bip-restore) replaces $SAVE_DIR, then relaunches this script. A
# copy that differs from the one this script last wrote came from a restore (or
# a hand-made backup): it becomes the live world. Otherwise the live file is at
# least as new as the copy and stays.
adopt_restored_world() {
  local copy="$SAVE_DIR/miscreated.db" sum=""
  [ -f "$copy" ] || return 0
  [ -f "$SAVE_SUM" ] && sum="$(cat "$SAVE_SUM")"
  if [ "$(md5sum "$copy" | cut -d' ' -f1)" != "$sum" ] || [ ! -f "$DB" ]; then
    if ! python3 -I "$SAVE_CHECK" "$copy"; then
      echo "WARNING: $copy fails SQLite's integrity check; keeping the live world" >&2
      return 0
    fi
    if [ -f "$DB" ]; then
      mkdir -p /game/.world-before-restore
      mv -f "$DB" /game/.world-before-restore/miscreated.db
      rm -f "$DB-journal"
    fi
    cp -p "$copy" "$DB"
    md5sum "$copy" | cut -d' ' -f1 > "$SAVE_SUM"
    echo "Restored world loaded from $copy (the replaced one is in /game/.world-before-restore)"
  fi
}

copy_loop() {
  trap 'exit 0' TERM INT
  trap '' HUP
  while sleep 60; do copy_world quiet; done
}

# --- Wine -----------------------------------------------------------------------
# CryEngine corrupts its heap at boot when Wine reports more than 64 logical
# CPUs (the host has 72; the container's CPU limit does not change what Wine
# reads from /sys). GE-Proton's Wine takes WINE_CPU_TOPOLOGY ("N:cpu,cpu,..."):
# report the container's CPU quota (at least 2, at most 16) on CPUs it may use.
cpu_topology() {
  local quota period n allowed list
  n="$(nproc)"
  if read -r quota period < /sys/fs/cgroup/cpu.max 2>/dev/null && [ "$quota" != max ]; then
    n=$(( (quota + period - 1) / period ))
  fi
  [ "$n" -lt 2 ] && n=2
  [ "$n" -gt 16 ] && n=16
  allowed="$(awk '/^Cpus_allowed_list/ { print $2 }' /proc/self/status)"
  list="$(echo "$allowed" | tr ',' '\n' | awk -F- '{ if (NF == 2) for (i = $1; i <= $2; i++) print i; else print $1 }' | head -n "$n" | paste -sd,)"
  n="$(echo "$list" | tr ',' '\n' | wc -l)"
  echo "$n:$list"
}
export WINE_CPU_TOPOLOGY="${MISCREATED_CPU_TOPOLOGY:-$(cpu_topology)}"

if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  "$WINE64" wineboot --init >/dev/null 2>&1 || true
  "$WINESERVER" -w || true
  find "$WINEPREFIX" -iname lsteamclient.dll -delete 2>/dev/null || true
  "$WINE64" reg delete 'HKCU\Software\Valve\Steam\ActiveProcess' /f >/dev/null 2>&1 || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm shim
# so the game can still stop cleanly; cleanup kills it afterwards.
"$WINESERVER" -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so "$WINESERVER" -p

cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # has exited by now, so kill what is left of Wine at once.
  pkill -KILL -u "$(id -u)" -f '\.exe( |$)|wineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
}

term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

game_pid() { pgrep -u "$(id -u)" -f '^(/game/|Z:.game.)Bin64_dedicated.MiscreatedServer\.exe' | head -n 1; }

STOPPING=""
SERVER_PID=""
COPY_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  STOPPING=1
  [ -n "$COPY_PID" ] && kill "$COPY_PID" 2>/dev/null
  local game
  game="$(game_pid)"
  # No quick clean exit exists: the server ignores a console Ctrl+C (with or
  # without a console), the console has no save command and no "shutdown"
  # (refused by its command whitelist), and "do_shutdown" saves only after a
  # 45 s countdown plus 30 s more. The world is a SQLite file that the server
  # commits every few minutes, so ending the process keeps the last commit and
  # SQLite rolls back the open transaction at the next start, as after a crash.
  echo "Stopping Miscreated: ending the server (pid ${game:-none}); the world keeps its last save"
  [ -n "$game" ] && kill -KILL "$game" 2>/dev/null
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" 2>/dev/null
  cleanup
  copy_world
  exit 0
}
trap stop_server TERM INT
trap '' HUP PIPE

adopt_restored_world
write_hosting_cfg

# The server moves each run's log to logbackups/ at the next start and never
# deletes one; keep the last 10. (It also keeps its own last 5 copies of the
# database in DatabaseBackups/, one per start; those stay.)
ls -1t /game/logbackups/*.log 2>/dev/null | tail -n +11 | while read -r old; do rm -f "$old"; done

world_state="new world"
[ -f "$DB" ] && world_state="existing world ($(stat -c %s "$DB") bytes)"
echo "Starting Miscreated: $world_state port=$PORT/udp query=$QUERY_PORT/udp voip=$((PORT + 3))/udp max_players=$MAX_PLAYERS restart_every=${RESTART_HOURS}h cpus=$WINE_CPU_TOPOLOGY password=$([ -n "$SERVER_PASSWORD" ] && echo set || echo none)"

copy_loop &
COPY_PID=$!

# The server restarts itself after sv_maxuptime hours: it kicks everyone,
# leaves the Steam list and exits. It then tries to run restart.bat, which the
# install does not ship, so nothing comes back on its own. This loop starts it
# again on the same world, unless a stop was requested or it keeps dying fast.
fast_exits=0
while :; do
  touch /game/.launch
  term_blocked "$WINE64" "$GAME_BIN" -sv_port "$PORT" +http_startserver +sv_maxplayers "$MAX_PLAYERS" \
    +map islands -mis_gameserverid 100 >/dev/null 2>&1 &
  SERVER_PID=$!
  started=$(date +%s)

  (
    trap '' TERM INT HUP
    # Wait for this run's log: the server moves the old one to logbackups/ first.
    for _ in $(seq 1 240); do
      [ -f "$LOG" ] && [ "$LOG" -nt /game/.launch ] && break
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.5
    done
    exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
  ) | /gameservers/_shared/mask-secrets MISCREATED_CONSOLE_PASSWORD MISCREATED_SERVER_PASSWORD |
    (trap '' TERM INT HUP; exec sed -u -e 's/\r$//' -e 's/\(authenticate \)[0-9a-f]*/\1***/') &

  set +e
  wait "$SERVER_PID"
  RC=$?
  set -e
  [ -n "$STOPPING" ] && break
  cleanup
  copy_world
  ran=$(( $(date +%s) - started ))
  if [ "$ran" -lt 300 ]; then fast_exits=$((fast_exits + 1)); else fast_exits=0; fi
  if [ "$fast_exits" -ge 3 ]; then
    echo "Miscreated exited 3 times within 5 minutes of starting (last code $RC); giving up"
    kill "$COPY_PID" 2>/dev/null || true
    exit 1
  fi
  echo "Miscreated exited with code $RC after ${ran}s (scheduled restart or crash); starting it again"
  "$WINESERVER" -k 2>/dev/null || true
  LD_PRELOAD=/usr/lib/bipops/noterm.so "$WINESERVER" -p
done
