#!/bin/bash
set -e

# Chivalry: Medieval Warfare dedicated server, Steam app 220070.
# Native 32-bit Linux UE3 (UDK) build, anonymous SteamCMD (~1.3 GB, build
# 5216959 of 2020-06-26, the same release as the client app 219640).
#   7777/udp  - game port (CHIVALRY_PORT), advertised to Steam
#   7779/udp  - Steam query port (CHIVALRY_QUERY_PORT), advertised to Steam
#   27960/tcp - the game's remote console (Torn Banner RCon protocol, the
#               admin password, SHA-1 challenge). Fixed port, never published:
#               it stays private inside the container. Admins use adminlogin
#               in the game.
# Settings live in /game/UDKGame/Config/bipops (-configsubdir=bipops with
# -nohomedir; without -nohomedir the server keeps them in ~/.local/share, which
# a container restart loses).

cd /game
ulimit -c 0

BIN=/game/Binaries/Linux/UDKGameServer-Linux
CONFIG_DIR=/game/UDKGame/Config/bipops
INI="$CONFIG_DIR/PCServer-UDKGame.ini"
STOCK_INI=/game/UDKGame/Config/PCServer-UDKGame.ini
COOKED=/game/UDKGame/CookedPCServer
PORT="${CHIVALRY_PORT:-7777}"
QUERY_PORT="${CHIVALRY_QUERY_PORT:-7779}"
MAX_PLAYERS="${CHIVALRY_MAX_PLAYERS:-32}"
DEFAULT_MAP=AOCTO-Hillside_P
MAP="${CHIVALRY_MAP:-$DEFAULT_MAP}"
# The stock rotation of PCServer-UDKGame.ini, used when CHIVALRY_MAP_ROTATION
# is empty.
STOCK_ROTATION="AOCTO-Hillside_P,AOCTO-Battlegrounds_v3_P,AOCLTS-Arena3_p,AOCTO-Darkforest_p,AOCTO-Stoneshill_P,AOCLTS-Moor_p,AOCFFA-ThroneRoomXL_P,AOCKOTH-Arena3_p,AOCTD-StoneshillVillage_P,AOCFFA-Moor_p,AOCLTS-ThroneRoom_P,AOCTD-Ruins_P,AOCLTS-StoneshillVillage_P,AOCKOTH-Moor_p,AOCFFA-StoneshillVillage_P,AOCLTS-Ruins_P,AOCFFA-Ruins_P,AOCKOTH-Hillside_P,AOCTD-ThroneRoom_P,AOCFFA-Arena3_p"

# update-game does not stop the boot when SteamCMD fails, so check here that
# the install is complete before launching a half-downloaded server.
manifest=/game/steamapps/appmanifest_220070.acf
if [ ! -f "$manifest" ] || ! grep -qE '"StateFlags"[[:space:]]+"4"' "$manifest" \
  || [ ! -s "$BIN" ] || [ "$(stat -c %s "$BIN")" -lt 200000000 ] \
  || [ ! -f "$COOKED/AOC.u" ] || [ ! -f "$STOCK_INI" ]; then
  echo "ERROR: the Chivalry server install in /game is incomplete (SteamCMD app 220070 did not finish)." >&2
  echo "ERROR: manifest=$( [ -f "$manifest" ] && grep -oE '"StateFlags"[[:space:]]+"[0-9]+"' "$manifest" || echo missing) binary=$( [ -f "$BIN" ] && stat -c %s "$BIN" || echo missing)" >&2
  echo "ERROR: restart the server to retry the download." >&2
  exit 1
fi

# Steamworks: the 2013-era libsteam_api looks for steamclient.so in
# ~/.steam/sdk32 and on LD_LIBRARY_PATH. steam_appid.txt (the client app id)
# is what makes the server log on to Steam and open the query port; without it
# the game port works but the server never lists.
mkdir -p "$HOME/.steam/sdk32"
ln -sf /usr/lib/steamcmd/linux32/steamclient.so "$HOME/.steam/sdk32/steamclient.so"
echo 219640 > /game/Binaries/Linux/steam_appid.txt
export LD_LIBRARY_PATH="/usr/lib/steamcmd/linux32:/game/Binaries/Linux/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Map names are file names of the stock install (<mode prefix>-<name>_p).
# Matching is case-insensitive like the engine's; anything else falls back.
map_file() {
  find "$COOKED" -path '*Sublevels*' -prune -o -type f -iname "$1.udk" -print -quit
}
canon_map() {
  local f
  f="$(map_file "$1")"
  [ -n "$f" ] || return 1
  basename "$f" .udk
}

if ! START_MAP="$(canon_map "$MAP")"; then
  echo "WARNING: map '$MAP' is not in the install; starting on $DEFAULT_MAP" >&2
  START_MAP="$DEFAULT_MAP"
fi

ROTATION=()
IFS=',' read -r -a wanted <<< "${CHIVALRY_MAP_ROTATION:-$STOCK_ROTATION}"
for m in "${wanted[@]}"; do
  m="$(echo "$m" | tr -d '[:space:]')"
  [ -n "$m" ] || continue
  if c="$(canon_map "$m")"; then
    ROTATION+=("$c")
  else
    echo "WARNING: rotation map '$m' is not in the install; skipped" >&2
  fi
done
[ "${#ROTATION[@]}" -gt 0 ] || ROTATION=("$START_MAP")

chmod +x "$BIN"

# First start: let the server generate its config folder, then stop it. A
# folder seeded by hand (even the stock PCServer-UDKGame.ini alone) makes the
# server abort within 2 s of the launch (SIGABRT, no output), and on one such
# abort under s6 it also deleted its own binary and steam_appid.txt
# (2026-12-28). The server writes the whole set (26 files) in a few seconds,
# PCServer-UDKGame.ini among the last ones.
generate_config() {
  local pid i
  echo "First start: generating the server config folder..."
  (cd /game/Binaries/Linux && exec "$BIN" "${DEFAULT_MAP}?steamsockets" -seekfreeloadingserver \
    -nohomedir -configsubdir=bipops -Port="$PORT" -QueryPort="$QUERY_PORT" </dev/null >/dev/null 2>&1) &
  pid=$!
  for i in $(seq 1 120); do
    if [ -s "$INI" ] && [ -s "$CONFIG_DIR/PCServer-UDKEngine.ini" ]; then
      sleep 3
      break
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill -TERM "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  if [ ! -s "$INI" ]; then
    echo "ERROR: the server did not generate $INI" >&2
    exit 1
  fi
  echo "First start: config folder generated ($(ls "$CONFIG_DIR" | wc -l) files)"
}
if [ ! -s "$INI" ]; then
  # A leftover partial folder from an interrupted first start would abort it.
  if [ -d "$CONFIG_DIR" ]; then
    mv "$CONFIG_DIR" "$CONFIG_DIR.incomplete.$(date +%s)"
  fi
  generate_config
fi

# The admin password is also the remote console password, and an EMPTY one
# lets anyone log in to the console (tested 2026-12-28). The console port is
# never published, but other containers on the host network can reach it, so
# without CHIVALRY_ADMIN_PASSWORD the server gets a random one per launch
# (nobody can log in as admin then).
if [ -n "${CHIVALRY_ADMIN_PASSWORD:-}" ]; then
  BIPOPS_CHIVALRY_ADMIN_SECRET="$CHIVALRY_ADMIN_PASSWORD"
else
  BIPOPS_CHIVALRY_ADMIN_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
fi
export BIPOPS_CHIVALRY_ADMIN_SECRET

# Managed keys, merged into the file in place: the server writes its own keys
# there (BannedIDs after an in-game ban), and those must survive a restart.
SPEC="$(mktemp)"
{
  printf '%s|%s|%s\n' "[Engine.GameReplicationInfo]" ServerName "${CHIVALRY_SERVER_NAME:-BipOps Chivalry Server}"
  printf '%s|%s|%s\n' "[Engine.GameInfo]" MaxPlayers "$MAX_PLAYERS"
  printf '%s|%s|%s\n' "[Engine.AccessControl]" GamePassword "${CHIVALRY_PASSWORD:-}"
  printf '%s|%s|%s\n' "[Engine.AccessControl]" AdminPassword "$BIPOPS_CHIVALRY_ADMIN_SECRET"
  # MapListIndex is the rotation position of the current map: a map change
  # goes to MapListIndex + 1, and the server writes the new position back.
  # Point it at the starting map, so the first change goes to the map after
  # it; a starting map outside the rotation points at the last entry, so the
  # rotation begins at its first map (tested 2026-12-28 with ROTATE_MAP).
  index=$(( ${#ROTATION[@]} - 1 ))
  for i in "${!ROTATION[@]}"; do
    if [ "${ROTATION[$i],,}" = "${START_MAP,,}" ]; then
      index=$i
      break
    fi
  done
  printf '%s|%s|%s\n' "[AOC.AOCGame]" MapListIndex "$index"
  for m in "${ROTATION[@]}"; do
    printf '%s|%s|%s\n' "[AOC.AOCGame]" Maplist "$m"
  done
} > "$SPEC"
python3 -I /gameservers/chivalry/ini-merge.py "$INI" "$SPEC"
rm -f "$SPEC"

ARGS=(
  "${START_MAP}?steamsockets"
  -seekfreeloadingserver
  -nohomedir
  -configsubdir=bipops
  -Port="$PORT"
  -QueryPort="$QUERY_PORT"
)
# shellcheck disable=SC2206
ARGS+=(${CHIVALRY_EXTRA_ARGS:-})

echo "Starting Chivalry server: map=$START_MAP port=$PORT query=$QUERY_PORT max_players=$MAX_PLAYERS rotation=${#ROTATION[@]} maps password=$([ -n "${CHIVALRY_PASSWORD:-}" ] && echo yes || echo no) admin_password=$([ -n "${CHIVALRY_ADMIN_PASSWORD:-}" ] && echo yes || echo no)"

# The server writes no log file on Linux and prints only Steam's startup lines;
# run-masked.sh still keeps both passwords out of anything it prints.
# Nothing to save on a stop (matches are not saved; the settings are written
# before the launch), so TERM ending the server at once is fine.
cd /game/Binaries/Linux
exec /gameservers/_shared/run-masked.sh CHIVALRY_PASSWORD CHIVALRY_ADMIN_PASSWORD BIPOPS_CHIVALRY_ADMIN_SECRET -- "$BIN" "${ARGS[@]}"
