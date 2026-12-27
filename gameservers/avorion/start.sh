#!/bin/bash
set -e

# Avorion dedicated server launch script.
# SteamCMD installs the native Linux server (app 565060) in /game. The galaxy
# (sectors, factions, players, admin.xml, server.ini) lives in
# /game/avorion-data/<galaxy>. The server writes all of its settings back to
# server.ini when it stops, so this script merges the BipOps-managed keys into
# that file before every start and leaves every other key as it is.
# Ports (see README): game 27000, query 27003, Steam query 27020 (all UDP; the
# game port is TCP+UDP only when Steam networking is off).

DATA=/game/avorion-data
GALAXY=galaxy
GDIR="$DATA/$GALAXY"
INI="$GDIR/server.ini"
mkdir -p "$GDIR"

# The host's core_pattern pipes cores to systemd-coredump on the Nomad node.
ulimit -c 0

# set_ini <section> <key> <value>: replace "key=..." in [section], or add it.
# Keys are unique across sections in Avorion's server.ini, so the key alone
# finds the line; a missing key is added under its section.
set_ini() {
  SECTION="$1" KEY="$2" VALUE="$3" perl -0pi -e '
    my ($s, $k, $v) = @ENV{qw(SECTION KEY VALUE)};
    $v =~ s/[\r\n]//g;
    unless (s/^\Q$k\E=.*$/$k=$v/m) {
      s/^\[\Q$s\E\][ \t]*\n/[$s]\n$k=$v\n/m or $_ .= (/\n\z/ || $_ eq "" ? "" : "\n") . "[$s]\n$k=$v\n";
    }
  ' "$INI"
}

bool() {
  case "${1,,}" in
  1 | true | yes | on) echo true ;;
  *) echo false ;;
  esac
}

# number <value> <default> <min> <max>: an integer in range, else the default.
number() {
  local v="$1"
  if [[ "$v" =~ ^-?[0-9]+$ ]] && [ "$v" -ge "$3" ] && [ "$v" -le "$4" ]; then
    echo "$v"
  else
    [ -n "$v" ] && echo "avorion: ignoring invalid value '$v', using $2" >&2
    echo "$2"
  fi
}

# The server ignores the whole file when it starts with a blank line, so a new
# file gets its four section headers up front and keys are inserted under them.
[ -s "$INI" ] || printf '[Game]\n[System]\n[Networking]\n[Administration]\n' >"$INI"

# A galaxy is created on the first start that finds no server.dat (the server
# writes it at the first save). Seed and scenario are read only then: the
# server's own notes say changing them later "can lead to broken saves", so
# they are never written into an existing galaxy.
if ! ls "$GDIR"/server.dat* >/dev/null 2>&1; then
  echo "avorion: creating a new galaxy in $GDIR"
  # Scenario 0 is Creative (infinite resources, the server sets that itself),
  # 1 is the normal game. A missing key creates a Creative galaxy.
  case "${AVORION_GAME_MODE:-normal}" in
  creative | Creative | 0) set_ini Game Scenario 0 ;;
  *) set_ini Game Scenario 1 ;;
  esac
  # Without a Seed key the server uses the seed "0" for every galaxy, so an
  # empty setting gets a random one.
  SEED="$(printf '%s' "${AVORION_SEED:-}" | tr -cd 'A-Za-z0-9' | cut -c1-32)"
  [ -n "$SEED" ] || SEED="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 10)"
  set_ini Game Seed "$SEED"
fi

# Difficulty -3 (Beginner) to 3 (Insane). Hardcore (2) and Insane (3) also make
# ship loss permanent: the server then sets HardcoreEnabled and PermaDestruction
# itself. Both are reset here so a lower difficulty turns that off again
# (tested on 2.6: PermaDestruction alone, or HardcoreEnabled alone, does nothing).
set_ini Game Difficulty "$(number "${AVORION_DIFFICULTY:-0}" 0 -3 3)"
set_ini Game HardcoreEnabled false
set_ini Game PermaDestruction false
COLLISION="${AVORION_COLLISION_DAMAGE:-1}"
[[ "$COLLISION" =~ ^(0(\.[0-9]+)?|1(\.0+)?)$ ]] || {
  echo "avorion: ignoring invalid collision damage '$COLLISION', using 1" >&2
  COLLISION=1
}
set_ini Game CollisionDamage "$COLLISION"
set_ini Game PlayerToPlayerDamage "$(bool "${AVORION_PVP_DAMAGE:-true}")"
set_ini Game sameStartSector "$(bool "${AVORION_SAME_START_SECTOR:-true}")"
set_ini System saveInterval "$(number "${AVORION_SAVE_INTERVAL:-300}" 300 60 3600)"

# Worker threads default to the host's core count (72 on the Nomad node); size
# them to the container's CPU limit instead.
THREADS=""
if [ -r /sys/fs/cgroup/cpu.max ]; then
  read -r QUOTA PERIOD </sys/fs/cgroup/cpu.max || true
  if [[ "$QUOTA" =~ ^[0-9]+$ ]] && [ "${PERIOD:-0}" -gt 0 ]; then
    THREADS=$(((QUOTA + PERIOD - 1) / PERIOD))
  fi
fi
[ -n "$THREADS" ] || THREADS=$(nproc)
[ "$THREADS" -ge 2 ] || THREADS=2
set_ini System workerThreads "$THREADS"
# The server's stats CSV and its own hourly backups (into the container's home
# folder, lost on restart) are not needed: rsnapshot backs up the galaxy.
set_ini System statsLogging false
set_ini System backups false

set_ini Networking isMultiplayer true
# Always listed: the server warns that players may not reach a server whose
# query port is not the default unless it is listed, and BipOps moves the
# ports. A password keeps a listed server private.
set_ini Networking isListed true
set_ini Networking useSteam true
set_ini Networking forceSteam false
# The remote console is plain-text TCP and BipOps exposes no port for it.
# Keep it off (it is disabled while the password is empty).
set_ini Networking rconPassword ""

set_ini Administration name "${AVORION_SERVER_NAME:-BipOps Avorion Server}"
set_ini Administration description "${AVORION_DESCRIPTION:-}"
set_ini Administration password "${AVORION_PASSWORD:-}"
set_ini Administration maxPlayers "$(number "${AVORION_MAX_PLAYERS:-10}" 10 1 64)"

PORT="${AVORION_PORT:-27000}"
QUERY_PORT="${AVORION_QUERY_PORT:-27003}"
STEAM_QUERY_PORT="${AVORION_STEAM_QUERY_PORT:-27020}"
STEAM_MASTER_PORT="${AVORION_STEAM_MASTER_PORT:-27021}"

ARGS=(
  --datapath "$DATA" --galaxy-name "$GALAXY"
  --port "$PORT" --query-port "$QUERY_PORT"
  --steam-query-port "$STEAM_QUERY_PORT" --steam-master-port "$STEAM_MASTER_PORT"
  --max-logs 10
)
# --admin adds to admin.xml; admins added in game (/admin -a) stay there.
ADMINS="$(printf '%s' "${AVORION_ADMINS:-}" | tr -c '0-9' ' ' | xargs)"
if [ -n "$ADMINS" ]; then
  # One --admin per id: a comma list adds only the first.
  for id in $ADMINS; do ARGS+=(--admin "$id"); done
fi

# The server reads console commands from stdin. Feed it from a FIFO so it never
# sees EOF and this script can poll the player list. Commands written too close
# together are merged by the server, so the poller is the only writer.
CONSOLE=/tmp/avorion-console
rm -f "$CONSOLE"
mkfifo "$CONSOLE"
exec 3<>"$CONSOLE"

# Player count: "/players" prints "online players (N):" followed by the names.
# The output filter prints that line only when the count changes (and every 10
# minutes), so the log is not flooded. 0 disables polling.
POLL_SECONDS="${AVORION_PLAYER_POLL_SECONDS:-30}"
POLL_PID=""
if [ "$POLL_SECONDS" -gt 0 ] 2>/dev/null; then
  (
    trap 'exit 0' TERM INT
    while sleep "$POLL_SECONDS"; do
      printf '/players\n' >&3
    done
  ) &
  POLL_PID=$!
fi

SERVER_PID=""
stop_server() {
  echo "Saving galaxy and stopping Avorion server..."
  [ -n "$POLL_PID" ] && kill "$POLL_PID" 2>/dev/null || true
  # SIGTERM makes the server save everything and shut down ("Server shutdown
  # successful."). s6 sends it to every process anyway; send it once more in
  # case only this script was signalled.
  kill -TERM "$SERVER_PID" 2>/dev/null || true
  for _ in $(seq 1 120); do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 0.5
  done
  exit 0
}
trap stop_server TERM INT

# Baseline so a relaunch never keeps a stale count.
echo "online players (0):"
echo "Starting Avorion Dedicated Server..."
echo "+ AvorionServer ${ARGS[*]}"
# The server loads data/scripts relative to its working directory and the
# local steamclient.so from it (Steam networking fails from anywhere else).
cd /game
export LD_LIBRARY_PATH=/game/linux64
# The output filter ignores TERM so the save messages still reach the log.
/game/bin/AvorionServer "${ARGS[@]}" <&3 \
  > >(trap "" TERM INT HUP; exec awk -W interactive '
    BEGIN { last = 0; polls = 0 }
    /^online players \([0-9]+\):$/ {
      n = $3; gsub(/[^0-9]/, "", n)
      if (n != last || polls % 20 == 0) { print; fflush() }
      last = n; polls++
      next
    }
    { print; fflush() }
  ') 2>&1 &
SERVER_PID=$!
wait "$SERVER_PID"
