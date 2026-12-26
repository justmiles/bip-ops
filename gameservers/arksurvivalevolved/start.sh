#!/bin/bash
set -e

# ARK: Survival Evolved dedicated server (native Linux x86-64, Unreal Engine 4).
# https://ark.wiki.gg/wiki/Dedicated_server_setup
#   7777/udp  - game (ARK_PORT); players join on this port
#   7778/udp  - raw UDP socket, always game port + 1 (not configurable)
#   27015/udp - Steam query (ARK_QUERY_PORT), answers A2S
#   27020/tcp - RCON (ARK_RCON_PORT), admin password login; stays inside the container

cd /game

# The server segfaults in teardown after every stop (after its save). The
# host's core_pattern pipes cores to systemd-coredump, so never dump one.
ulimit -c 0

PORT="${ARK_PORT:-7777}"
QUERY_PORT="${ARK_QUERY_PORT:-27015}"
RCON_PORT="${ARK_RCON_PORT:-27020}"
MAP="${ARK_MAP:-TheIsland}"
DEFAULT_MAP=TheIsland
SESSION_NAME="${ARK_SESSION_NAME:-BipOps ARK Server}"
MAX_PLAYERS="${ARK_MAX_PLAYERS:-10}"
SAVED=/game/ShooterGame/Saved
INI_DIR="$SAVED/Config/LinuxServer"
INI="$INI_DIR/GameUserSettings.ini"
LOG="$SAVED/Logs/ShooterGame.log"
BIN=/game/ShooterGame/Binaries/Linux/ShooterGameServer

# Official maps and the memory (MiB) each needs: the idle
# memory measured after boot (JUST-76: The Island 5.7 GB, Lost Island 8.1 GB,
# Genesis Part 2 12.5 GB) plus about 2.5 GB for players (50-150 MB each) and growth. A map that does not
# fit in this container's memory limit would be OOM-killed in a loop, so the
# default map is hosted instead (same idea as the Warzone 2100 size limit).
declare -A MAP_MIB=(
  [TheIsland]=8192
  [TheCenter]=8192
  [ScorchedEarth_P]=7680
  [Ragnarok]=9216
  [Aberration_P]=8192
  [Extinction]=7680
  [Valguero_P]=8704
  [Genesis]=10240
  [CrystalIsles]=10240
  [Gen2]=15360
  [LostIsland]=11264
  [Fjordur]=9216
)
if [ -z "${MAP_MIB[$MAP]:-}" ]; then
  echo "WARNING: ARK_MAP='$MAP' is not one of: ${!MAP_MIB[*]}; using $DEFAULT_MAP" >&2
  MAP="$DEFAULT_MAP"
fi
# cgroup v2, then v1. "max" or a huge v1 value means no limit.
LIMIT_BYTES="$(cat /sys/fs/cgroup/memory.max 2>/dev/null || cat /sys/fs/cgroup/memory/memory.limit_in_bytes 2>/dev/null || echo max)"
if [[ "$LIMIT_BYTES" =~ ^[0-9]+$ ]] && [ "$LIMIT_BYTES" -lt $((1 << 50)) ]; then
  LIMIT_MIB=$((LIMIT_BYTES / 1048576))
  if [ "${MAP_MIB[$MAP]}" -gt "$LIMIT_MIB" ] && [ "$MAP" != "$DEFAULT_MAP" ]; then
    echo "Map $MAP needs about $((MAP_MIB[$MAP] / 1024)) GB of memory but this server has $((LIMIT_MIB / 1024)) GB; hosting $DEFAULT_MAP instead. Pick a larger server size to play $MAP."
    MAP="$DEFAULT_MAP"
  fi
fi

int_or_default() { # name value default min max
  if [[ "$2" =~ ^[0-9]+$ ]] && [ "$2" -ge "$4" ] && [ "$2" -le "$5" ]; then echo "$2"; else
    echo "WARNING: $1='$2' is not a whole number from $4 to $5; using $3" >&2; echo "$3"; fi
}
dec_or_default() { # name value default
  if [[ "$2" =~ ^[0-9]+(\.[0-9]+)?$ ]] && [ "$(awk -v v="$2" 'BEGIN { print (v > 0 && v <= 1000) }')" = 1 ]; then echo "$2"; else
    echo "WARNING: $1='$2' is not a number above 0 (up to 1000); using $3" >&2; echo "$3"; fi
}
bool_ini() { case "${1,,}" in true|1|yes|on) echo True ;; *) echo False ;; esac; }

MAX_PLAYERS="$(int_or_default ARK_MAX_PLAYERS "$MAX_PLAYERS" 10 1 255)"
PORT="$(int_or_default ARK_PORT "$PORT" 7777 1024 65534)"
DIFFICULTY="$(dec_or_default ARK_DIFFICULTY "${ARK_DIFFICULTY:-5.0}" 5.0)"
XP="$(dec_or_default ARK_XP_MULTIPLIER "${ARK_XP_MULTIPLIER:-1.0}" 1.0)"
TAMING="$(dec_or_default ARK_TAMING_MULTIPLIER "${ARK_TAMING_MULTIPLIER:-1.0}" 1.0)"
HARVEST="$(dec_or_default ARK_HARVEST_MULTIPLIER "${ARK_HARVEST_MULTIPLIER:-1.0}" 1.0)"
# Session names with '?' would break the map URL the server parses; the name is
# kept in the INI anyway, so just drop the characters the INI cannot hold.
SESSION_NAME="$(printf '%s' "$SESSION_NAME" | tr -d '\r\n')"

# The admin password unlocks admin commands in game ("enablecheats <password>")
# and the RCON login. If none is set, generate one and keep it on the game volume.
ADMIN_PASSWORD="${ARK_ADMIN_PASSWORD:-}"
if [ -z "$ADMIN_PASSWORD" ]; then
  ADMIN_FILE=/game/.ark-admin-password
  [ -s "$ADMIN_FILE" ] || (umask 077; head -c 18 /dev/urandom | base64 | tr -d '/+=' > "$ADMIN_FILE")
  ADMIN_PASSWORD="$(cat "$ADMIN_FILE")"
  echo "ARK_ADMIN_PASSWORD is not set; using the generated password in $ADMIN_FILE"
fi

# Merge managed keys into one INI section. The server rewrites
# GameUserSettings.ini on every stop and keeps keys it does not know, so the file
# is edited in place, never re-rendered. Values travel through the environment
# so awk does not interpret escapes; keys are passed as "Key=ENVNAME".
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

mkdir -p "$INI_DIR" "$SAVED/Logs"
K_SessionName="$SESSION_NAME" K_Port="$PORT" K_QueryPort="$QUERY_PORT" \
  ini_merge "$INI" '[SessionSettings]' SessionName Port QueryPort
K_MaxPlayers="$MAX_PLAYERS" ini_merge "$INI" '[/Script/Engine.GameSession]' MaxPlayers
# Passwords live only in the INI: the server logs its full command line.
K_ServerPassword="${ARK_SERVER_PASSWORD:-}" \
K_ServerAdminPassword="$ADMIN_PASSWORD" \
K_RCONEnabled=True \
K_RCONPort="$RCON_PORT" \
K_ServerPVE="$(bool_ini "${ARK_PVE:-false}")" \
K_DifficultyOffset=1.0 \
K_OverrideOfficialDifficulty="$DIFFICULTY" \
K_XPMultiplier="$XP" \
K_TamingSpeedMultiplier="$TAMING" \
K_HarvestAmountMultiplier="$HARVEST" \
  ini_merge "$INI" '[ServerSettings]' ServerPassword ServerAdminPassword RCONEnabled RCONPort \
    ServerPVE DifficultyOffset OverrideOfficialDifficulty XPMultiplier TamingSpeedMultiplier \
    HarvestAmountMultiplier

# Steamworks looks for the 64-bit steamclient.so in ~/.steam/sdk64.
mkdir -p "$HOME/.steam/sdk64"
ln -sfn /game/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"
chmod +x "$BIN"

ARGS=(
  "$MAP?listen?Port=$PORT?QueryPort=$QUERY_PORT?MaxPlayers=$MAX_PLAYERS"
  -server
  -log
  # Without this the log file is written only when the server exits.
  -FORCELOGFLUSH
)
if [ "${ARK_BATTLEYE:-true}" != "true" ]; then
  ARGS+=(-NoBattlEye)
fi
# shellcheck disable=SC2206
ARGS+=(${ARK_EXTRA_ARGS:-})

# Start the log fresh so the follower below shows only this run.
[ -f "$LOG" ] && mv -f "$LOG" "$SAVED/Logs/ShooterGame.prev.log"

# The server saves the world on SIGTERM and SIGINT ("Saving world... World Save
# Complete", about 1s for a fresh world) and then crashes in teardown. s6 and
# bip-stop-game TERM every bipops process, so the server gets the signal
# directly. This script ignores TERM so it can wait for the save and keep the
# log follower running until the end.
SERVER_PID=""
STOPPING=0
trap 'STOPPING=1; echo "Stop requested; ARK saves the world before it exits"' TERM INT HUP

mask() { exec sed -u -E 's/((Server|Admin|Spectator)?Password=)[^?& ]*/\1***/Ig'; }

echo "Starting ARK: Survival Evolved server: map=$MAP port=$PORT (+1) query=$QUERY_PORT max_players=$MAX_PLAYERS"
"$BIN" "${ARGS[@]}" > >(trap '' TERM INT HUP; mask) 2>&1 &
SERVER_PID=$!
(trap '' TERM INT HUP; exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null) | (trap '' TERM INT HUP; mask) &

STATUS=0
while :; do
  STATUS=0
  wait "$SERVER_PID" || STATUS=$?
  kill -0 "$SERVER_PID" 2>/dev/null || break
done
sleep 1
echo "ARK server exited with status $STATUS"
# After a stop request the server crashes in teardown once the save is done
# (SIGSEGV 139 or SIGABRT 134 seen); that is a normal stop.
if [ "$STOPPING" = 1 ] && [ "$STATUS" -gt 128 ]; then exit 0; fi
exit "$STATUS"
