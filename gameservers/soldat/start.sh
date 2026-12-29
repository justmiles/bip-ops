#!/bin/bash
set -e

# Soldat Dedicated Server 2.8.2 / game 1.7.1 (Steam app 638500), native 32-bit Linux.
#
# The server always reads /game/soldat.ini and /game/mapslist.txt (its -c option is ignored),
# and a Steam validate puts the stock files back, so both are rewritten from SOLDAT_* at every
# start. Passwords stay in soldat.ini, never on the command line or in the log.
#
# The server also opens a remote admin port on TCP <game port> (Soldat Admin protocol). The
# platform publishes TCP and UDP for the game port, so that port is reachable from outside: it
# never runs with a short or empty admin password (a random one per launch instead).
#
# Ban lists and the in-game admin IP list live in /game/bipops-data (the backup dir); they are
# copied into /game before the launch and copied back while the server runs.

cd /game

# A crash must not dump a core on the Nomad host (core_pattern pipes to systemd-coredump).
ulimit -c 0

DATA=/game/bipops-data
KEEP_FILES=(banned.txt bannedhw.txt remote.txt)
mkdir -p "$DATA"

if [ ! -x /game/soldatserver ] || [ ! -s /game/maps/Arena.pms ]; then
  echo "ERROR: Soldat install is incomplete (soldatserver or maps/Arena.pms missing). Not starting."
  exit 1
fi

# One line of text: no control characters (a newline would start a new ini key), trimmed,
# at most $1 characters.
clean() {
  local max=$1
  shift
  printf '%s' "$*" | tr -d '\000-\037\177' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | cut -c "1-$max"
}

bool() {
  case "$(echo "${1:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')" in
    true | 1 | yes | on) echo 1 ;;
    *) echo 0 ;;
  esac
}

# number <value> <default> <min> <max>
number() {
  local v
  v=$(echo "${1:-}" | tr -d '[:space:]')
  if ! [[ "$v" =~ ^[0-9]+$ ]]; then
    echo "$2"
  elif [ "$v" -lt "$3" ]; then
    echo "$3"
  elif [ "$v" -gt "$4" ]; then
    echo "$4"
  else
    echo "$((10#$v))"
  fi
}

PORT=$(number "${SOLDAT_PORT:-}" 23073 1024 65525)
MAXPLAYERS=$(number "${SOLDAT_MAXPLAYERS:-}" 16 2 32)
[ "${SOLDAT_MAXPLAYERS:-0}" = "0" ] && MAXPLAYERS=16
# The game cuts the name at 24 characters.
NAME=$(clean 24 "${SOLDAT_SERVER_NAME:-BipOps Soldat Server}")
[ -n "$NAME" ] || NAME="BipOps Soldat Server"
GAMEPW=$(clean 32 "${SOLDAT_PASSWORD:-}")
TIMELIMIT=$(number "${SOLDAT_TIME_LIMIT:-}" 10 1 120)
REALISTIC=$(bool "${SOLDAT_REALISTIC:-false}")
SURVIVAL=$(bool "${SOLDAT_SURVIVAL:-false}")
LOBBY=$(bool "${SOLDAT_PUBLIC:-true}")

ADMINPW=$(clean 32 "${SOLDAT_ADMIN_PASSWORD:-}")
if [ "${#ADMINPW}" -lt 8 ]; then
  if [ -n "$ADMINPW" ]; then
    echo "The admin password is shorter than 8 characters; using a random one for this run instead (in-game admin is off)"
  fi
  ADMINPW=$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 24 || true)
fi
# Masked in the log below (mask-secrets reads the value from the environment).
export SOLDAT_RUN_ADMIN_PASSWORD="$ADMINPW" SOLDAT_RUN_PASSWORD="$GAMEPW"

# --- Game mode, score limit, maps ---------------------------------------------
MODE=$(echo "${SOLDAT_GAMEMODE:-ctf}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
case "$MODE" in
  dm) STYLE=0 PREFIX="" TEAMS=0 LIMIT_DEFAULT=30 ;;
  pm) STYLE=1 PREFIX="" TEAMS=0 LIMIT_DEFAULT=30 ;;
  tm) STYLE=2 PREFIX="" TEAMS=2 LIMIT_DEFAULT=60 ;;
  ctf) STYLE=3 PREFIX=ctf_ TEAMS=2 LIMIT_DEFAULT=10 ;;
  rm) STYLE=4 PREFIX="" TEAMS=0 LIMIT_DEFAULT=30 ;;
  inf) STYLE=5 PREFIX=inf_ TEAMS=2 LIMIT_DEFAULT=90 ;;
  htf) STYLE=6 PREFIX=htf_ TEAMS=2 LIMIT_DEFAULT=80 ;;
  *)
    echo "Unknown game mode '$MODE'; using ctf"
    MODE=ctf STYLE=3 PREFIX=ctf_ TEAMS=2 LIMIT_DEFAULT=10
    ;;
esac
LIMIT=$(number "${SOLDAT_SCORE_LIMIT:-}" 0 0 999)
[ "$LIMIT" -gt 0 ] || LIMIT=$LIMIT_DEFAULT

# Every installed map (maps/<name>.pms), with the file's own case.
mapfile -t ALL_MAPS < <(find /game/maps -maxdepth 1 -type f -name '*.pms' -printf '%f\n' | sed 's/\.pms$//' | sort)
POOL=()
if [ -n "${SOLDAT_MAPS//[[:space:],]/}" ]; then
  IFS=',' read -r -a wanted <<<"$SOLDAT_MAPS"
  for w in "${wanted[@]}"; do
    w=$(echo "$w" | tr -d '[:space:]')
    [ -n "$w" ] || continue
    m=$(printf '%s\n' "${ALL_MAPS[@]}" | grep -ixF -- "$w" | head -1 || true)
    if [ -n "$m" ]; then
      POOL+=("$m")
    else
      echo "Map '$w' is not installed; leaving it out of the map list"
    fi
  done
fi
if [ "${#POOL[@]}" -eq 0 ]; then
  # Stock maps made for the mode: ctf_/inf_/htf_ maps for flag and infiltration modes, the
  # unprefixed maps for the others. Shuffled so each start begins on another map.
  if [ -n "$PREFIX" ]; then
    mapfile -t POOL < <(printf '%s\n' "${ALL_MAPS[@]}" | grep "^$PREFIX" | shuf)
  else
    mapfile -t POOL < <(printf '%s\n' "${ALL_MAPS[@]}" | grep -vE '^(ctf|inf|htf)_' | shuf)
  fi
fi
printf '%s\r\n' "${POOL[@]}" >/game/mapslist.txt

# --- Bots ---------------------------------------------------------------------
# Random_Bots (no suffix) adds nothing on this build; Random_Bots_1 fills the free-for-all
# modes and Random_Bots_1/_2 the alpha and bravo teams (checked with REFRESHX).
BOTS=$(number "${SOLDAT_BOTS:-}" 0 0 31)
if [ "$BOTS" -ge "$MAXPLAYERS" ]; then
  BOTS=$((MAXPLAYERS - 1))
  echo "Bots take player slots; using $BOTS bots for $MAXPLAYERS slots"
fi
if [ "$TEAMS" -eq 2 ]; then
  BOTS1=$(((BOTS + 1) / 2)) BOTS2=$((BOTS / 2))
else
  BOTS1=$BOTS BOTS2=0
fi

# --- Persistent lists -----------------------------------------------------------
for f in "${KEEP_FILES[@]}"; do
  if [ -f "$DATA/$f" ]; then
    cp "$DATA/$f" "/game/$f"
  elif [ -f "/game/$f" ]; then
    cp "/game/$f" "$DATA/$f"
  fi
done
sync_back() {
  local f
  for f in "${KEEP_FILES[@]}"; do
    if [ -f "/game/$f" ] && ! cmp -s "/game/$f" "$DATA/$f"; then
      cp "/game/$f" "$DATA/.$f.tmp" && mv -f "$DATA/.$f.tmp" "$DATA/$f"
    fi
  done
}

# The server writes daily console, game and kill logs under /game/logs (its output also goes to
# the container log). Keep two days.
find /game/logs -type f -mtime +1 -delete 2>/dev/null || true

# --- soldat.ini -------------------------------------------------------------------
# All stock keys, in the stock order, with the BipOps values. Written with printf so no value
# is ever read as shell or template syntax.
{
  printf '[GAME]\r\n'
  printf '%s\r\n' "Debug_Mode=0" "Respawn_Time=180" "MinWaveRespawn_Time=120" "MaxWaveRespawn_Time=240"
  for k in Deathmatch Pointmatch Teammatch; do
    printf '%s_Limit=%s\r\n' "$k" "$LIMIT"
  done
  printf 'Capture_Limit=%s\r\nRambomatch_Limit=%s\r\nInfiltration_Limit=%s\r\nHold_Limit=%s\r\n' "$LIMIT" "$LIMIT" "$LIMIT" "$LIMIT"
  printf 'GameStyle=%s\r\n' "$STYLE"
  printf '%s\r\n' "Friendly_Fire=0" "Guns_Collide=0" "Kits_Collide=0" "Loop_Maps=1" "Bonus_Frequency=0" \
    "Bonus_FlameGod=0" "Bonus_Predator=0" "Bonus_Berserker=0" "Bonus_Vest=0" "Bonus_Cluster=0"
  printf 'Time_Limit=%s\r\nSurvival_Mode=%s\r\nSurvival_Clear_Weapons=0\r\nRealistic_Mode=%s\r\nWeapons_Mode=0\r\n' \
    "$TIMELIMIT" "$SURVIVAL" "$REALISTIC"
  for i in $(seq 1 14); do printf 'Weapon_%s=1\r\n' "$i"; done
  printf 'Max_Grenades=3\r\nRandom_Bots=0\r\nRandom_Bots_1=%s\r\nRandom_Bots_2=%s\r\nRandom_Bots_3=0\r\nRandom_Bots_4=0\r\n' "$BOTS1" "$BOTS2"
  printf '%s\r\n' "Logging=1" "Stationary_Guns=0" "Bullet_Time=0" "NoSniperLine=1" "Advance_Amount=1" \
    "Blue_Points_Time=5" "Red_Points_Capture=30" "HTF_Points_Time=5" "Radio=1" "AntiSpy_Chat=0" ""
  printf '[NETWORK]\r\n'
  printf 'Port=%s\r\nMax_Players=%s\r\nDefault_Remote_Host=\r\n' "$PORT" "$MAXPLAYERS"
  printf 'Game_Password=%s\r\nAdmin_Password=%s\r\n' "$GAMEPW" "$ADMINPW"
  printf 'Connection=Internet\r\nLobby_Register=%s\r\nASE_Register=0\r\nLobby_IP=\r\n' "$LOBBY"
  printf 'Server_Name=%s\r\n' "$NAME"
  printf '%s\r\n' "Clanmatch=0" "Internet_Connection=3" "Greeting_Message=Welcome" "Greeting_Message2=" \
    "Greeting_Message3=" "Server_Info=" "Min_Ping=0" "Max_Ping=400" "Balance_Teams=0" "Dont_Forward=0" \
    "Vote_Percent=60" "Compression=1" "Max_Spectators=10" "Spectator_Chat=1" "Allow_Download=1" \
    "MaxConnections=50" "Flooding_Packets_LAN=80" "Flooding_Packets_Internet=42" "Vote_Cheat_Warnings=8" \
    "Max_KnifeCheat_Warnings=14" "Disable_AntiCheat_Kick=0" "LogFilesUpdate=300" "Max_Flood_Warnings=4" \
    "Max_Ping_Warnings=10" "T1_Snapshot=35" "T1_MajorSnapshot=19" "T1_DeadSnapshot=50" "T1_Heartbeat=135" \
    "T1_Delta=4" "T1_Ping=21" "T1_ThingSnapshot=31" "External_Anti_Cheat=0" "Disable_Minimap=1" \
    "Advanced_Spectate=1" ""
  printf '[BOTS]\r\nDifficulty=50\r\nChat=0\r\n'
} >/game/soldat.ini.new
chmod 600 /game/soldat.ini.new
mv -f /game/soldat.ini.new /game/soldat.ini

GAMEPW_STATE=off
[ -n "$GAMEPW" ] && GAMEPW_STATE=on
echo "Starting Soldat: port=$PORT mode=$MODE maps=${#POOL[@]} first=${POOL[0]} limit=$LIMIT time=${TIMELIMIT}m maxplayers=$MAXPLAYERS bots=$BOTS realistic=$REALISTIC survival=$SURVIVAL lobby=$LOBBY password=$GAMEPW_STATE"

# --- Player count -------------------------------------------------------------------
# REFRESHX over the admin port returns a fixed record for 32 slots: names (25 bytes each), HWIDs
# (12 each), then team per slot (255 = free) at offset 1184 and the IPv4 per slot at 1536. Bots
# have IP 0.0.0.0, so only slots with an IP are counted.
count_players() {
  local out="$HOME/.soldat-refreshx"
  SOLDAT_PW="$ADMINPW" SOLDAT_P="$PORT" timeout 6 bash -c '
    exec 5<>"/dev/tcp/127.0.0.1/$SOLDAT_P" || exit 1
    printf "%s\r\n" "$SOLDAT_PW" >&5
    sleep 1
    printf "REFRESHX\r\n" >&5
    timeout 2 cat <&5 >"$1"
    exit 0' _ "$out" 2>/dev/null || return 1
  local off
  off=$(grep -abo 'REFRESHX' "$out" | tail -1 | cut -d: -f1)
  [ -n "$off" ] || return 1
  od -An -tu1 -v -j "$((off + 10))" "$out" | tr -s ' ' '\n' | sed '/^$/d' |
    awk '{ b[NR - 1] = $1 } END {
      if (NR < 1944) exit 1
      n = 0
      for (i = 0; i < 32; i++) {
        if (b[1184 + i] == 255) continue
        if (b[1536 + i * 4] + b[1537 + i * 4] + b[1538 + i * 4] + b[1539 + i * 4] > 0) n++
      }
      print n
    }'
}

# --- Launch -------------------------------------------------------------------------
export LD_LIBRARY_PATH="/game:${LD_LIBRARY_PATH}"
# The server block-buffers its output on a pipe (FreePascal flushes only full 256-byte buffers:
# the ready line came 45 s late), so it runs on a pty (pty-run.py), where every line is flushed.
# The server sets its own TERM handler and shuts down cleanly on TERM.
# The output filter ignores TERM so it drains the shutdown lines. It drops the pty's CRs, masks
# both passwords and a password changed from the admin console, and drops the connect and
# disconnect lines of the local player-count poll.
/gameservers/_shared/pty-run.py 400 ./soldatserver </dev/null > >(
  trap '' TERM INT HUP
  exec /gameservers/_shared/mask-secrets SOLDAT_RUN_ADMIN_PASSWORD SOLDAT_RUN_PASSWORD |
    sed -u -E \
      -e 's/\r+$//' \
      -e '/^Admin (connected|disconnected) \(127\.0\.0\.1\)\.\r?$/d' \
      -e '/^Admin thread exception raised in _execute_ Connection Closed Gracefully\. \(127\.0\.0\.1\)\.\r?$/d' \
      -e 's#(/password ).*#\1***#I' \
      -e 's#(Server password changed to ).*#\1***#I'
) 2>&1 &
GAME=$!

(
  trap 'exit 0' TERM
  last="" printed=0
  while kill -0 "$GAME" 2>/dev/null; do
    sleep 30 &
    wait $! || true
    sync_back || true
    n=$(count_players) || continue
    now=$(date +%s)
    if [ "$n" != "$last" ] || [ $((now - printed)) -ge 600 ]; then
      echo "[bipops] Players online: $n"
      last=$n printed=$now
    fi
  done
) &
POLL=$!

stop() {
  # No set -e here: s6 also TERMs this script's children during a stop.
  set +e
  trap '' TERM INT HUP
  echo "Stopping Soldat"
  kill -TERM "$POLL" 2>/dev/null
  # $GAME is pty-run.py, which ignores TERM; the server itself takes it.
  pkill -TERM -x soldatserver 2>/dev/null
  for _ in $(seq 1 40); do
    kill -0 "$GAME" 2>/dev/null || break
    sleep 0.25
  done
  kill -KILL "$GAME" 2>/dev/null
  wait "$GAME" 2>/dev/null
  sync_back
  exit 0
}
trap stop TERM INT HUP

rc=0
wait "$GAME" || rc=$?
kill -TERM "$POLL" 2>/dev/null || true
sync_back || true
exit "$rc"
