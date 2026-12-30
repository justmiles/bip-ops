#!/bin/bash
set -e

# Factorio headless server launch script.
#
# install.sh puts the official headless build in /game/factorio (replaced as a whole on an
# update). Everything the server writes lives outside it:
#   /game/factorio-write  config.ini, mods/mod-list.json, server-settings.json, logs (not backed up)
#   /game/factorio-data   saves/ (world + autosaves), admin list, ban list, markers (backupdir)
# write-data/saves is a symlink to /game/factorio-data/saves, so autosaves land in the backup
# and --start-server-load-latest loads the newest save (exit save or autosave).
#
# Port: UDP $FACTORIO_PORT (default 34197). RCON stays on 127.0.0.1:27015 with a random
# password per launch, written to /home/bipops/.bipops-rcon-secret for svc-metrics.
#
# Stop: Factorio saves the loaded world on SIGTERM ("Quitting: signal", "Saving map as ...")
# and exits, so the server is exec'd and gets the container's TERM directly.

GAME=/game/factorio
BIN="$GAME/bin/x64/factorio"
WRITE=/game/factorio-write
DATA=/game/factorio-data
SAVES="$DATA/saves"
RCON_SECRET_FILE=/home/bipops/.bipops-rcon-secret
RCON_PORT=27015

log() { echo "[bipops] $*"; }

installed_version() {
  "$BIN" --version 2>/dev/null | sed -n 's/^Version: \([0-9][0-9.]*\) .*/\1/p' | head -n 1
}
version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}
# One-line text: drop control characters (a name cannot break the JSON or the log).
clean_text() { printf '%s' "$1" | tr -d '\000-\037\177'; }
bool() {
  case "${1,,}" in
  true | 1 | yes | on) echo true ;;
  false | 0 | no | off) echo false ;;
  *) echo "$2" ;;
  esac
}
# uint VALUE DEFAULT MIN MAX
uint() {
  local v="${1//[[:space:]]/}"
  if [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge "$3" ] && [ "$v" -le "$4" ]; then
    echo "$((10#$v))"
  else
    echo "$2"
  fi
}

cd /game

VERSION=$(installed_version)
if [ -z "$VERSION" ]; then
  log "ERROR: Factorio is not installed in $GAME (see the install log above)."
  exit 1
fi

mkdir -p "$WRITE/mods" "$SAVES"
chmod 700 "$WRITE" "$DATA"
ln -sfn "$SAVES" "$WRITE/saves"
# Factorio writes <save>.tmp.zip and renames it when the save is complete. A save cut by a
# KILL leaves the partial .tmp.zip next to the intact previous save (load-latest skips it).
find "$SAVES" -maxdepth 1 -name '*.tmp.zip' -delete

# Never let an older build open a world a newer build has run (Factorio refuses to load
# it). install.sh already refuses the download; this covers a restore or manual change.
WORLD_VERSION=""
[ -f "$DATA/.world-version" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$DATA/.world-version")
if [ -n "$(ls -A "$SAVES" 2>/dev/null)" ] && [ -n "$WORLD_VERSION" ] && version_lt "$VERSION" "$WORLD_VERSION"; then
  log "ERROR: Factorio $VERSION is installed, but this world was last run by Factorio $WORLD_VERSION."
  log "ERROR: An older version cannot load it. Set the Factorio version to stable or $WORLD_VERSION or newer."
  exit 1
fi

cat >"$WRITE/config.ini" <<EOF
[path]
read-data=__PATH__executable__/../../data
write-data=$WRITE
EOF

# --- Expansion (Space Age, Quality, Elevated Rails and the Recycler they need) ---------
# The headless build ships the expansion mods and turns them all on by default; a player
# without the expansion cannot join such a server, so the default here is off.
# Loading an expansion world with the expansion off silently migrates it and deletes the
# expansion content on the next save, so once a world has had it on, it stays on.
EXPANSION=$(bool "${FACTORIO_SPACE_AGE:-false}" false)
WORLD_EXPANSION=""
[ -f "$DATA/.expansion" ] && WORLD_EXPANSION=$(tr -dc 'a-z' <"$DATA/.expansion")
if [ -n "$(ls -A "$SAVES" 2>/dev/null)" ]; then
  if [ "$WORLD_EXPANSION" == "true" ] && [ "$EXPANSION" == "false" ]; then
    log "WARNING: This world was played with the Space Age expansion. Turning it off would delete"
    log "WARNING: the expansion content from the world, so the expansion stays on for this world."
    EXPANSION=true
  elif [ "$WORLD_EXPANSION" == "false" ] && [ "$EXPANSION" == "true" ]; then
    log "Turning on the Space Age expansion for an existing world: the world is converted on load"
    log "and cannot be played without the expansion afterwards."
  fi
fi
MODS_JSON='{"mods":[{"name":"base","enabled":true}'
for mod in elevated-rails quality recycler space-age; do
  if [ -d "$GAME/data/$mod" ]; then
    MODS_JSON="$MODS_JSON,{\"name\":\"$mod\",\"enabled\":$EXPANSION}"
  fi
done
MODS_JSON="$MODS_JSON]}"
printf '%s\n' "$MODS_JSON" | jq . >"$WRITE/mods/mod-list.json"
log "Factorio $VERSION, Space Age expansion: $([ "$EXPANSION" == true ] && echo on || echo off)"

# --- Server settings, rewritten at every start from the shipped example ------------------
# Lua console commands: "true", "false" or "admins-only". Factorio wants a JSON string
# here; a JSON true/false makes it refuse to host ("Value must be a string").
ALLOW_COMMANDS="${FACTORIO_ALLOW_COMMANDS:-admins-only}"
case "${ALLOW_COMMANDS,,}" in
true | false | admins-only) ALLOW_COMMANDS="${ALLOW_COMMANDS,,}" ;;
*) ALLOW_COMMANDS=admins-only ;;
esac

jq 'with_entries(select(.key | startswith("_comment") | not))
  | .name = $name
  | .description = $description
  | .tags = []
  | .max_players = $max_players
  | .visibility = {"public": false, "lan": false}
  | .username = "" | .password = "" | .token = ""
  | .game_password = $game_password
  | .require_user_verification = $verify
  | .allow_commands = $allow_commands
  | .autosave_interval = $autosave_interval
  | .autosave_slots = $autosave_slots
  | .afk_autokick_interval = $afk
  | .auto_pause = $auto_pause' \
  --arg name "$(clean_text "${FACTORIO_SERVER_NAME:-BipOps Factorio Server}")" \
  --arg description "$(clean_text "${FACTORIO_DESCRIPTION:-}")" \
  --arg game_password "$(clean_text "${FACTORIO_PASSWORD:-}")" \
  --arg allow_commands "$ALLOW_COMMANDS" \
  --argjson max_players "$(uint "${FACTORIO_MAX_PLAYERS:-0}" 0 0 65535)" \
  --argjson verify "$(bool "${FACTORIO_VERIFY_USERS:-true}" true)" \
  --argjson autosave_interval "$(uint "${FACTORIO_AUTOSAVE_INTERVAL:-10}" 10 1 1440)" \
  --argjson autosave_slots "$(uint "${FACTORIO_AUTOSAVE_SLOTS:-5}" 5 1 100)" \
  --argjson afk "$(uint "${FACTORIO_AFK_KICK:-0}" 0 0 1440)" \
  --argjson auto_pause "$(bool "${FACTORIO_AUTO_PAUSE:-true}" true)" \
  "$GAME/data/server-settings.example.json" >"$WRITE/server-settings.json.tmp"
mv "$WRITE/server-settings.json.tmp" "$WRITE/server-settings.json"
chmod 600 "$WRITE/server-settings.json"

# Admins: factorio.com user names, comma separated. Nobody is admin by default.
jq -n --arg admins "$(clean_text "${FACTORIO_ADMINS:-}")" \
  '$admins | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0)) | unique' \
  >"$DATA/server-adminlist.json"
# The ban list is written by the server itself (/ban, /unban) and kept in the backup.
[ -s "$DATA/server-banlist.json" ] || echo '[]' >"$DATA/server-banlist.json"

# --- New world ------------------------------------------------------------------------
# Seed and preset only apply when there is no save yet.
if [ -z "$(ls -A "$SAVES" 2>/dev/null)" ]; then
  CREATE_ARGS=()
  SEED="${FACTORIO_MAP_SEED//[[:space:]]/}"
  if [ -n "$SEED" ]; then
    if [[ "$SEED" =~ ^[0-9]+$ ]] && [ "${#SEED}" -le 10 ] && [ "$SEED" -le 4294967295 ]; then
      CREATE_ARGS+=(--map-gen-seed "$SEED")
    else
      log "WARNING: map seed '$SEED' is not a number from 0 to 4294967295; using a random seed."
    fi
  fi
  PRESET="${FACTORIO_MAP_PRESET:-default}"
  PRESET="${PRESET,,}"
  case "$PRESET" in
  default | "") ;;
  rich-resources | marathon | death-world | death-world-marathon | rail-world | ribbon-world | lakes | island)
    CREATE_ARGS+=(--preset "$PRESET")
    ;;
  *) log "WARNING: unknown map preset '$PRESET'; using the default map settings." ;;
  esac
  log "Creating a new world (preset: ${PRESET:-default}, seed: ${SEED:-random})..."
  "$BIN" -c "$WRITE/config.ini" --mod-directory "$WRITE/mods" \
    --create "$SAVES/world.zip" "${CREATE_ARGS[@]}"
  echo "$EXPANSION" >"$DATA/.expansion"
fi
[ -f "$DATA/.expansion" ] || echo "$EXPANSION" >"$DATA/.expansion"
# A loaded world with the expansion on is an expansion world from now on.
[ "$EXPANSION" == "true" ] && echo true >"$DATA/.expansion"

# The world is saved by this version from now on.
if [ -z "$WORLD_VERSION" ] || version_lt "$WORLD_VERSION" "$VERSION"; then
  echo "$VERSION" >"$DATA/.world-version"
fi

# --- RCON (local only, random password per launch) -----------------------------------
FACTORIO_RCON_PASSWORD=$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 24)
export FACTORIO_RCON_PASSWORD
(
  umask 077
  printf '%s' "$FACTORIO_RCON_PASSWORD" >"$RCON_SECRET_FILE"
)

PORT=$(uint "${FACTORIO_PORT:-34197}" 34197 1 65535)
export FACTORIO_PASSWORD

ulimit -c 0
cd "$GAME"
# Factorio prints the RCON password as <private> itself; run-masked also hides the join
# password and the RCON password should any other line carry them.
exec /gameservers/_shared/run-masked.sh FACTORIO_PASSWORD FACTORIO_RCON_PASSWORD -- \
  "$BIN" -c "$WRITE/config.ini" --mod-directory "$WRITE/mods" \
  --start-server-load-latest \
  --server-settings "$WRITE/server-settings.json" \
  --server-adminlist "$DATA/server-adminlist.json" \
  --server-banlist "$DATA/server-banlist.json" \
  --port "$PORT" \
  --rcon-bind "127.0.0.1:$RCON_PORT" \
  --rcon-password "$FACTORIO_RCON_PASSWORD"
