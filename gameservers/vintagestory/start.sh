#!/bin/bash
set -e

# Vintage Story dedicated server launch script.
#
# install.sh puts the official Linux server in /game/vintagestory (replaced as a whole on an
# update) and the .NET runtime it needs in /game/.dotnet/<channel>. Everything the server
# writes lives in its data path, /game/vintagestory-data (the backupdir):
#   serverconfig.json        settings; BipOps rewrites its keys at every start and keeps the
#                            rest (roles, groups, anything an admin set with /serverconfig)
#   Playerdata/              player roles, bans, whitelist (the server's own JSON files)
#   Saves/default.vcdbs      the live world, one SQLite database in WAL mode (not backed up
#                            directly: a copy taken mid-write could be damaged)
#   bipops-save/             a consistent copy of the world, the one the backups hold
#   Logs/, Cache/, Backups/, BackupSaves/   not backed up
#
# World copies: while the server runs, the copy loop takes a consistent copy of the live
# world with SQLite's online backup API every 10 minutes when the world changed. After a
# clean stop the server has merged its WAL into the database, so the copy is a hard link
# (instant, inside the stop grace); the next start turns it back into a separate file before
# the server opens the world again. A copy that differs from the one this script wrote last
# came from a restore and becomes the live world at the next start.
#
# Port: $VINTAGESTORY_PORT (default 42420), TCP and UDP on the same number.
# Console: /tmp/vintagestory-console is a FIFO on the server's stdin (server commands).
# Stop: the server saves the world on SIGTERM ("Server termination event SIGTERM received",
# "World saved!") and exits.

GAME=/game/vintagestory
DATA=/game/vintagestory-data
SAVES="$DATA/Saves"
WORLD="$SAVES/default.vcdbs"
COPY_DIR="$DATA/bipops-save"
COPY="$COPY_DIR/default.vcdbs"
COPY_MARK="$DATA/.bipops-save-stat"
COPY_TMP=/game/.vintagestory-copy
CONFIG="$DATA/serverconfig.json"
CONSOLE=/tmp/vintagestory-console
DOTNET_BASE=/game/.dotnet
SQLITE_TOOL=/gameservers/vintagestory/world-copy.py

log() { echo "[bipops] $*"; }

version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}
# One-line text: drop control characters (a value cannot break the JSON or the log).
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
  if [[ "$v" =~ ^[0-9]+$ ]] && [ "${#v}" -le 9 ] && [ "$((10#$v))" -ge "$3" ] && [ "$((10#$v))" -le "$4" ]; then
    echo "$((10#$v))"
  else
    echo "$2"
  fi
}

cd /game

CHANNEL=$(jq -r '.runtimeOptions.framework.version // empty' "$GAME/VintagestoryServer.runtimeconfig.json" 2>/dev/null |
  sed -n 's/^\([0-9]*\.[0-9]*\)\..*/\1/p')
DOTNET="$DOTNET_BASE/$CHANNEL/dotnet"
if [ -z "$CHANNEL" ] || [ ! -f "$GAME/VintagestoryServer.dll" ] || [ ! -x "$DOTNET" ]; then
  log "ERROR: Vintage Story or the .NET runtime it needs is not installed (see the install log above)."
  exit 1
fi
export DOTNET_ROOT="$DOTNET_BASE/$CHANNEL"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
# .NET watches JSON config files with inotify; the host's inotify limit is shared by every
# container of the uid, and a .NET server dies at boot when it runs out.
export DOTNET_USE_POLLING_FILE_WATCHER=1
VERSION=$(cd "$GAME" && timeout 60 "$DOTNET" VintagestoryServer.dll --version 2>/dev/null |
  tr -d '\r' | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1)
if [ -z "$VERSION" ]; then
  log "ERROR: the installed Vintage Story server does not start (no version)."
  exit 1
fi

mkdir -p "$DATA" "$SAVES" "$COPY_DIR"
chmod 700 "$DATA"
rm -rf "$COPY_TMP"

# --- World copy and restore ---------------------------------------------------------
copy_stat() { stat -c '%i %s %Y' "$COPY" 2>/dev/null || true; }
mark_copy() { copy_stat >"$COPY_MARK"; }

if [ -f "$COPY" ] && [ "$(copy_stat)" != "$(cat "$COPY_MARK" 2>/dev/null)" ]; then
  # Not the copy this script made last: it came from a restore (or by hand).
  if python3 -I "$SQLITE_TOOL" check "$COPY"; then
    if [ -f "$WORLD" ]; then
      mkdir -p /game/.vintagestory-world-before-restore
      mv -f "$WORLD" /game/.vintagestory-world-before-restore/default.vcdbs
    fi
    rm -f "$WORLD-wal" "$WORLD-shm"
    cp -p "$COPY" "$WORLD.tmp"
    mv -f "$WORLD.tmp" "$WORLD"
    mark_copy
    log "Restored world loaded from the backup (the replaced one is in /game/.vintagestory-world-before-restore)."
  else
    log "WARNING: the world copy in $COPY_DIR fails SQLite's integrity check; keeping the live world."
  fi
elif [ -f "$COPY" ] && [ -f "$WORLD" ] && [ "$(stat -c %i "$COPY")" == "$(stat -c %i "$WORLD")" ]; then
  # The hard link from the last stop: give the backups their own file again before the
  # server writes to the live one.
  mkdir -p "$COPY_TMP"
  cp -p "$WORLD" "$COPY_TMP/default.vcdbs"
  mv -f "$COPY_TMP/default.vcdbs" "$COPY"
  mark_copy
fi
[ -f "$WORLD" ] || rm -f "$WORLD-wal" "$WORLD-shm"

# Never let an older server open a world a newer one has run. install.sh already refuses
# the download; this covers a restore or a manual change.
WORLD_VERSION=""
[ -f "$DATA/.world-version" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$DATA/.world-version")
if [ -f "$WORLD" ] && [ -n "$WORLD_VERSION" ] && version_lt "$VERSION" "$WORLD_VERSION"; then
  log "ERROR: Vintage Story $VERSION is installed, but this world was last run by Vintage Story $WORLD_VERSION."
  log "ERROR: An older version must not open it. Set the Vintage Story version to stable, latest or $WORLD_VERSION or newer."
  exit 1
fi

# --- serverconfig.json ----------------------------------------------------------------
# Generated by the server itself once, then edited in place: only the keys below are
# BipOps', the rest (roles, player groups, admin edits) is kept.
if ! jq -e 'type == "object"' "$CONFIG" >/dev/null 2>&1; then
  [ -f "$CONFIG" ] && mv -f "$CONFIG" "$CONFIG.broken"
  log "Writing a default serverconfig.json..."
  (cd "$GAME" && timeout 120 "$DOTNET" VintagestoryServer.dll --dataPath "$DATA" --genconfig >/dev/null 2>&1) || true
  if ! jq -e 'type == "object"' "$CONFIG" >/dev/null 2>&1; then
    log "ERROR: the server did not write $CONFIG."
    exit 1
  fi
fi

PORT=$(uint "${VINTAGESTORY_PORT:-42420}" 42420 1 65535)
WHITELIST=$(bool "${VINTAGESTORY_WHITELIST:-false}" false)
NEW_WORLD=false
[ -f "$WORLD" ] || NEW_WORLD=true

PLAYSTYLE="${VINTAGESTORY_PLAYSTYLE:-surviveandbuild}"
PLAYSTYLE="${PLAYSTYLE,,}"
# Codes, world types and lang codes from the playstyles the survival and creative mods ship.
case "$PLAYSTYLE" in
surviveandbuild | exploration | wildernesssurvival | homosapiens) WORLDTYPE=standard LANGCODE="preset-$PLAYSTYLE" ;;
creativebuilding) WORLDTYPE=superflat LANGCODE=creativebuilding ;;
*)
  log "WARNING: unknown play style '$PLAYSTYLE'; using surviveandbuild."
  PLAYSTYLE=surviveandbuild WORLDTYPE=standard LANGCODE=preset-surviveandbuild
  ;;
esac
WORLD_SIZE="${VINTAGESTORY_WORLD_SIZE:-1024000}"
case "$WORLD_SIZE" in
1024000 | 600000 | 512000 | 384000 | 256000 | 102400 | 51200) ;;
*)
  log "WARNING: world size '$WORLD_SIZE' is not one of 1024000, 600000, 512000, 384000, 256000, 102400, 51200; using 1024000."
  WORLD_SIZE=1024000
  ;;
esac
SEED="${VINTAGESTORY_SEED//[[:space:]]/}"
if [ -n "$SEED" ] && ! [[ "$SEED" =~ ^-?[0-9]{1,10}$ && "$SEED" -ge -2147483648 && "$SEED" -le 2147483647 ]]; then
  log "WARNING: seed '$SEED' is not a whole number from -2147483648 to 2147483647; using a random seed."
  SEED=""
fi

# The game's own default; {0} is the player name. (A literal default inside ${VAR:-...}
# would end at the first "}".)
DEFAULT_WELCOME='Welcome {0}, may you survive well and prosper'

jq '.ServerName = $name
  | .ServerDescription = (if $description == "" then null else $description end)
  | .WelcomeMessage = $welcome
  | .Ip = null
  | .Port = $port
  | .Upnp = false
  | .AdvertiseServer = false
  | .MaxClients = $max_clients
  | .Password = (if $password == "" then null else $password end)
  | .WhitelistMode = (if $whitelist then 2 else 1 end)
  | .OnlyWhitelisted = $whitelist
  | .VerifyPlayerAuth = true
  | .AllowPvP = $pvp
  | .PassTimeWhenEmpty = false
  | .HostedMode = false
  | .StartupCommands = null
  | .WorldConfig.SaveFileLocation = $world
  | if $new_world then
      .WorldConfig.Seed = (if $seed == "" then null else $seed end)
      | .WorldConfig.PlayStyle = $playstyle
      | .WorldConfig.PlayStyleLangCode = $langcode
      | .WorldConfig.WorldType = $worldtype
      | .WorldConfig.WorldConfiguration = ((.WorldConfig.WorldConfiguration // {})
          + {"worldWidth": $size, "worldLength": $size})
      | .WorldConfig.MapSizeY = null
    else . end' \
  --arg name "$(clean_text "${VINTAGESTORY_SERVER_NAME:-BipOps Vintage Story Server}")" \
  --arg description "$(clean_text "${VINTAGESTORY_DESCRIPTION:-}")" \
  --arg welcome "$(clean_text "${VINTAGESTORY_WELCOME_MESSAGE:-$DEFAULT_WELCOME}")" \
  --arg password "$(clean_text "${VINTAGESTORY_PASSWORD:-}")" \
  --argjson port "$PORT" \
  --argjson max_clients "$(uint "${VINTAGESTORY_MAX_PLAYERS:-16}" 16 1 256)" \
  --argjson whitelist "$WHITELIST" \
  --argjson pvp "$(bool "${VINTAGESTORY_PVP:-true}" true)" \
  --arg world "$WORLD" \
  --argjson new_world "$NEW_WORLD" \
  --arg seed "$SEED" \
  --arg playstyle "$PLAYSTYLE" \
  --arg langcode "$LANGCODE" \
  --arg worldtype "$WORLDTYPE" \
  --arg size "$WORLD_SIZE" \
  "$CONFIG" >"$CONFIG.tmp"
chmod 600 "$CONFIG.tmp"
mv -f "$CONFIG.tmp" "$CONFIG"

if [ "$NEW_WORLD" == true ]; then
  log "Vintage Story $VERSION, creating a new world (play style: $PLAYSTYLE, size: $WORLD_SIZE, seed: ${SEED:-random})"
else
  log "Vintage Story $VERSION, loading the existing world (new-world options do not apply)"
fi

# The world is opened by this version from now on.
if [ -z "$WORLD_VERSION" ] || version_lt "$WORLD_VERSION" "$VERSION"; then
  echo "$VERSION" >"$DATA/.world-version"
fi

# Old log sets the server archives itself; keep the volume and the backups small.
find "$DATA/Logs" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null || true

# --- Admins ---------------------------------------------------------------------------
# VINTAGESTORY_ADMINS: comma-separated Vintage Story account names. Nobody is admin by
# default. Each listed name gets the admin role at every start (/op resolves the name with
# the Vintage Story auth server, so a player who never joined works too). A name that was
# listed before and is not any more goes back to the default role. Admins made in game
# (/op) stay unless they were on the list before.
ADMINS=$(clean_text "${VINTAGESTORY_ADMINS:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' |
  grep -E '^[A-Za-z0-9_.-]{1,32}$' | sort -fu || true)
while IFS= read -r n; do
  [ -z "$n" ] || [[ "$n" =~ ^[A-Za-z0-9_.-]{1,32}$ ]] || log "WARNING: admin '$n' is not a Vintage Story account name; skipped."
done < <(clean_text "${VINTAGESTORY_ADMINS:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'; echo)
PREV_ADMINS=""
[ -f "$DATA/.bipops-admins" ] && PREV_ADMINS=$(cat "$DATA/.bipops-admins")
REMOVED_ADMINS=$(comm -23 <(printf '%s\n' "$PREV_ADMINS" | sed '/^$/d' | sort -f) \
  <(printf '%s\n' "$ADMINS" | sed '/^$/d' | sort -f) 2>/dev/null || true)
DEFAULT_ROLE=$(jq -r '.DefaultRoleCode // "suplayer"' "$CONFIG")

# --- Launch ---------------------------------------------------------------------------
rm -f "$CONSOLE"
mkfifo -m 600 "$CONSOLE"
exec 3<>"$CONSOLE"

SERVER_PID=""
COPY_PID=""

# Hard link the stopped world as the backup copy when the server merged its WAL on exit,
# else (crash) take a consistent copy with SQLite.
final_copy() {
  [ -f "$WORLD" ] || return 0
  if [ ! -s "$WORLD-wal" ]; then
    ln -f "$WORLD" "$COPY.link" && mv -f "$COPY.link" "$COPY" && mark_copy && log "World copy for the backup linked." && return 0
  fi
  copy_once && log "World copy for the backup written."
  return 0
}

stop_server() {
  trap '' TERM INT
  log "Stopping Vintage Story (the server saves the world on SIGTERM)..."
  [ -n "$COPY_PID" ] && kill -TERM "$COPY_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" 2>/dev/null || true
  [ -n "$COPY_PID" ] && wait "$COPY_PID" 2>/dev/null || true
  final_copy
  exit 0
}
trap stop_server TERM INT

# The ready line of THIS launch: the server moves the previous logs to Logs/Archive at start, so
# only a server-main.log newer than the launch stamp counts.
LAUNCH_STAMP=/tmp/vintagestory-launch
wait_ready() {
  for _ in $(seq 1 900); do
    if [ "$DATA/Logs/server-main.log" -nt "$LAUNCH_STAMP" ] &&
      grep -q 'Dedicated Server now running' "$DATA/Logs/server-main.log" 2>/dev/null; then
      return 0
    fi
    kill -0 "$SERVER_PID" 2>/dev/null || return 1
    sleep 1
  done
  return 1
}

copy_once() {
  rm -rf "$COPY_TMP"
  mkdir -p "$COPY_TMP"
  if python3 -I "$SQLITE_TOOL" copy "$WORLD" "$COPY_TMP/default.vcdbs"; then
    mv -f "$COPY_TMP/default.vcdbs" "$COPY"
    mark_copy
    return 0
  fi
  return 1
}

# Copy loop: a consistent copy of the live world once the server is ready (a new world then has
# a copy for the first backup), then every 10 minutes when it changed.
copy_loop() {
  trap 'exit 0' TERM INT
  local last="" now
  wait_ready || exit 0
  while true; do
    if [ -f "$WORLD" ]; then
      now=$(stat -c '%s %Y' "$WORLD" "$WORLD-wal" 2>/dev/null | tr '\n' ' ')
      if [ "$now" != "$last" ] || [ ! -f "$COPY" ]; then
        copy_once && last="$now"
      fi
    fi
    sleep 600 &
    wait $! || true
  done
}

# Admin commands go in once the server takes console commands (after the ready line).
send_admins() {
  local n
  wait_ready || return 0
  while IFS= read -r n; do
    [ -n "$n" ] && printf '/player %s role %s\n' "$n" "$DEFAULT_ROLE" >&3 && sleep 2
  done <<<"$REMOVED_ADMINS"
  while IFS= read -r n; do
    [ -n "$n" ] && printf '/op %s\n' "$n" >&3 && sleep 2
  done <<<"$ADMINS"
  printf '%s\n' "$ADMINS" | sed '/^$/d' >"$DATA/.bipops-admins"
}

export VINTAGESTORY_PASSWORD
ulimit -c 0
touch "$LAUNCH_STAMP"
cd "$GAME"
# The server does not print the password; run-masked hides it should any line carry it.
/gameservers/_shared/run-masked.sh VINTAGESTORY_PASSWORD -- \
  "$DOTNET" VintagestoryServer.dll --dataPath "$DATA" --port "$PORT" <&3 &
SERVER_PID=$!
copy_loop &
COPY_PID=$!
send_admins &

set +e
wait "$SERVER_PID"
STATUS=$?
while kill -0 "$SERVER_PID" 2>/dev/null; do
  wait "$SERVER_PID"
  STATUS=$?
done
kill -TERM "$COPY_PID" 2>/dev/null
wait "$COPY_PID" 2>/dev/null
final_copy
exit "$STATUS"
