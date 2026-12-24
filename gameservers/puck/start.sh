#!/bin/bash
set -e

# Puck dedicated server (native Linux Unity build, headless, anonymous SteamCMD app 3481440).
#   30609/tcp+udp - one port (PUCK_PORT): UDP for gameplay, TCP for the server list ping.
# The server registers with Puck's own backend (not Steam) using this port, so publish
# it with the same number outside as inside.
#
# Everything that must survive a restart lives in /game/puck-data (the backupdir):
#   server_config.json                   settings; managed keys are merged in below
#   public_game_mode_config.json         public mode phase durations etc. (game creates it)
#   competitive_game_mode_config.json    competitive mode + team assignments
#   admin_steam_ids.json, banned_steam_ids.json, banned_ip_addresses.json,
#   whitelisted_steam_ids.json           JSON arrays of strings, saved by the game on change
# SteamCMD validate only touches depot files, so nothing here is reset by an update.

cd /game

DATA_DIR=/game/puck-data
LOG_DIR=/game/puck-logs
CONFIG="$DATA_DIR/server_config.json"
mkdir -p "$DATA_DIR" "$LOG_DIR"

# Older layouts (or a manual install) may have left the lists next to the binary.
for f in admin_steam_ids.json banned_steam_ids.json banned_ip_addresses.json \
         whitelisted_steam_ids.json public_game_mode_config.json competitive_game_mode_config.json; do
  if [ -f "/game/$f" ] && [ ! -e "$DATA_DIR/$f" ]; then mv "/game/$f" "$DATA_DIR/$f"; fi
done

# --- Settings -------------------------------------------------------------
PORT="${PUCK_PORT:-30609}"
NAME="${PUCK_SERVER_NAME:-BipOps Puck Server}"
MAX_PLAYERS="${PUCK_MAX_PLAYERS:-12}"
if ! [ "$MAX_PLAYERS" -ge 2 ] 2>/dev/null; then MAX_PLAYERS=12; fi
PASSWORD="${PUCK_PASSWORD:-}"
TICK_RATE="${PUCK_TICK_RATE:-200}"
if ! [ "$TICK_RATE" -ge 30 ] 2>/dev/null; then TICK_RATE=200; fi
GAME_MODE="${PUCK_GAME_MODE:-public}"
case "$GAME_MODE" in public|competitive) ;; *) GAME_MODE=public ;; esac
bool() { case "${1,,}" in true|1|yes|on) echo true ;; *) echo false ;; esac; }
IS_PUBLIC=$(bool "${PUCK_PUBLIC:-true}")
USE_VOIP=$(bool "${PUCK_VOIP:-false}")
USE_WHITELIST=$(bool "${PUCK_USE_WHITELIST:-false}")

CURRENT='{}'
if [ -s "$CONFIG" ]; then
  if ! CURRENT=$(sed '1s/^\xEF\xBB\xBF//' "$CONFIG" | jq -c . 2>/dev/null); then
    echo "server_config.json is not valid JSON; keeping it as server_config.json.invalid and starting fresh"
    cp -f "$CONFIG" "$CONFIG.invalid"
    CURRENT='{}'
  fi
fi

# Managed keys come from the environment; everything else (level, approvalTimeout,
# keys added by newer builds) is kept. Mods listed in PUCK_MODS are added and
# enabled; mods already in the file keep their flags.
echo "$CURRENT" | jq \
  --argjson port "$PORT" \
  --arg name "$NAME" \
  --argjson max "$MAX_PLAYERS" \
  --arg password "$PASSWORD" \
  --argjson tick "$TICK_RATE" \
  --argjson public "$IS_PUBLIC" \
  --argjson voip "$USE_VOIP" \
  --argjson whitelist "$USE_WHITELIST" \
  --arg mode "$GAME_MODE" \
  --arg mods "${PUCK_MODS:-}" \
  '.port = $port
   | .name = $name
   | .maxPlayers = $max
   | .password = (if $password == "" then null else $password end)
   | .tickRate = $tick
   | .isPublic = $public
   | .useVoip = $voip
   | .useWhitelist = $whitelist
   | .gameMode = $mode
   | .level = (.level // "default")
   | .mods = (.mods // [])
   | reduce ($mods | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(test("^[0-9]+$"))))[] as $id
       (.; if any(.mods[]; .id == $id)
           then .mods |= map(if .id == $id then .isEnabled = true else . end)
           else .mods += [{"id": $id, "isEnabled": true, "isClientRequired": false}] end)' \
  > "$CONFIG.tmp"
mv -f "$CONFIG.tmp" "$CONFIG"

# Admins from PUCK_ADMIN_STEAM_IDS are added to the admin list (never removed, so
# admins added by hand stay). The game reloads the file when it changes.
ADMINS_FILE="$DATA_DIR/admin_steam_ids.json"
EXISTING='[]'
if [ -s "$ADMINS_FILE" ]; then
  EXISTING=$(jq -c 'if type == "array" then map(tostring) else [] end' "$ADMINS_FILE" 2>/dev/null || echo '[]')
fi
if [ -n "${PUCK_ADMIN_STEAM_IDS:-}" ] || [ ! -s "$ADMINS_FILE" ]; then
  echo "$EXISTING" | jq --arg add "${PUCK_ADMIN_STEAM_IDS:-}" \
    '(. + ($add | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(test("^[0-9]{17}$"))))) | unique' \
    > "$ADMINS_FILE.tmp"
  mv -f "$ADMINS_FILE.tmp" "$ADMINS_FILE"
fi

ARGS=(
  --serverConfigPath "$CONFIG"
  --logPath "$LOG_DIR/Puck.log"
  --adminSteamIdsPath "$ADMINS_FILE"
  --bannedSteamIdsPath "$DATA_DIR/banned_steam_ids.json"
  --bannedIpAddressesPath "$DATA_DIR/banned_ip_addresses.json"
  --whitelistedSteamIdsPath "$DATA_DIR/whitelisted_steam_ids.json"
  --publicGameModeConfigPath "$DATA_DIR/public_game_mode_config.json"
  --competitiveGameModeConfigPath "$DATA_DIR/competitive_game_mode_config.json"
)

# Keep the 5 newest rotated logs.
ls -1t "$LOG_DIR"/Puck.*.log 2>/dev/null | tail -n +6 | xargs -r rm -f
if [ -f "$LOG_DIR/Puck.log" ]; then mv -f "$LOG_DIR/Puck.log" "$LOG_DIR/Puck.$(date +%Y%m%d-%H%M%S).log"; fi

# --- Run --------------------------------------------------------------------
# Puck handles SIGTERM itself: it cancels the match, closes its ports and exits in
# about a second, well inside s6's 3s KILL grace. Lists and settings are saved by the
# game whenever they change, so nothing extra has to be written on stop.
# Do not hand the host a core dump if Unity crashes in teardown.
ulimit -c 0

echo "Starting Puck: name='$NAME' port=$PORT max_players=$MAX_PLAYERS mode=$GAME_MODE public=$IS_PUBLIC password=$([ -n "$PASSWORD" ] && echo set || echo none)"
echo "[BipOps] Players online 0/$MAX_PLAYERS"

# Unity's stdout repeats the game log plus engine noise; keep it in a file and
# follow the game log instead, so s6-log, Loki and svc-metrics see clean lines.
./start_server.sh "${ARGS[@]}" > "$LOG_DIR/stdout.log" 2>&1 &
SERVER_PID=$!

stop_server() {
  echo "Stopping Puck server..."
  kill -TERM "$SERVER_PID" 2>/dev/null || true
  for _ in $(seq 1 40); do
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.25
  done
  kill -KILL "$SERVER_PID" 2>/dev/null || true
  exit 0
}
trap stop_server TERM INT

# Follow the game log. The item catalog reply is one ~30 KB line: cut long lines
# so Loki stays readable, and mask anything that looks like a password.
(
  trap '' TERM INT
  for _ in $(seq 1 120); do
    [ -f "$LOG_DIR/Puck.log" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 0.5
  done
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG_DIR/Puck.log" 2>/dev/null \
    | sed -u -E -e 's/("password" *: *)"[^"]*"/\1"***"/Ig' -e 's/^(.{1500}).+$/\1 ...[truncated]/'
) &
TAIL_PID=$!

set +e
wait "$SERVER_PID"
CODE=$?
set -e
wait "$TAIL_PID" 2>/dev/null || true
if [ "$CODE" -ne 0 ]; then
  echo "Puck exited with code $CODE; last output:"
  grep -v -E '^\s|^\[20' "$LOG_DIR/stdout.log" | tail -n 30 || true
fi
exit "$CODE"
