#!/bin/bash
set -e

# Luanti (Minetest) dedicated server launch script.
#
# The engine is /opt/luanti/bin/luantiserver, built into the image from the tagged upstream
# source. install.sh puts the world's game in /game/luanti/games/<folder> (from ContentDB).
# Everything the server keeps lives in /game/luanti-data (the backupdir):
#   minetest.conf          settings; rewritten from the environment at every start
#   world/                 the world: world.mt (gameid, backends), map_meta.txt (seed,
#                          mapgen), env_meta.txt, ipban.txt and the game's own text files,
#                          plus the live SQLite databases map.sqlite, players.sqlite,
#                          auth.sqlite (logins) and mod_storage.sqlite (not backed up
#                          directly: a copy taken mid-write could be damaged)
#   bipops-save/           consistent copies of those databases, the ones the backups hold
#
# WAL: start.sh puts the existing databases in WAL mode before every launch (the engine never
# sets a journal mode and keeps it; a new world's are converted at its next start). In the engine's default rollback-journal mode a reader blocks the
# server's commits: copying a 40 MB map made the server log "locked for 250 ms; this causes
# lag", and the engine gives up on a database locked for 3 s. In WAL mode the copy never blocks.
#
# Database copies: while the server runs, the copy loop takes a consistent copy of each live
# database with SQLite's online backup API every 5 minutes when it changed (and once at
# ready, so a new world has copies for its first backup). After a clean stop the server has
# committed everything (no journal left), so the copies are hard links (instant, inside the
# stop grace); the next start turns them back into separate files before the server opens
# the world. Copies that differ from the ones this script wrote last came from a restore and
# become the live world at the next start.
#
# Port: $LUANTI_PORT (default 30000), UDP.
# Stop: the server saves the world and exits on SIGTERM/SIGINT ("got SIGTERM, shutting down").

. /gameservers/luanti/games.sh

ENGINE=/opt/luanti/bin/luantiserver
export LUANTI_USER_PATH=/game/luanti
DATA=/game/luanti-data
WORLD="$DATA/world"
CONF="$DATA/minetest.conf"
COPY_DIR="$DATA/bipops-save"
COPY_MARK="$DATA/.bipops-save-stat"
DB_TOOL=/gameservers/luanti/luanti-db.py
READY_FLAG=/tmp/luanti-ready

log() { echo "[bipops] $*"; }

version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}
# One line of text for minetest.conf: control characters (line breaks) dropped and spaces
# trimmed, so a value cannot add a setting. "{" (a settings group) and a leading '"""' (a
# multi-line value) would change how the engine reads the following lines: dropped too.
clean_text() {
  local v
  v=$(printf '%s' "$1" | tr -d '\000-\037\177' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  case "$v" in
  '{' | '"""'*) v="" ;;
  esac
  printf '%s' "$v"
}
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

VERSION=$(engine_version)
if [ -z "$VERSION" ]; then
  log "ERROR: the Luanti server in /opt/luanti does not start (no version)."
  exit 1
fi

mkdir -p "$DATA" "$WORLD" "$COPY_DIR"
chmod 700 "$DATA"

# --- Game -----------------------------------------------------------------------------
NEW_WORLD=false
[ -f "$WORLD/world.mt" ] || NEW_WORLD=true
REQUESTED=$(game_info "${LUANTI_GAME:-voxelibre}")
if [ -z "$REQUESTED" ]; then
  log "WARNING: unknown game '${LUANTI_GAME}'; using voxelibre."
  REQUESTED=$(game_info voxelibre)
fi
if [ "$NEW_WORLD" == true ]; then
  INFO="$REQUESTED"
else
  WORLD_GAMEID=$(world_gameid "$WORLD")
  INFO=$(game_info "$WORLD_GAMEID")
  if [ -z "$INFO" ]; then
    log "ERROR: the world was made with the game '$WORLD_GAMEID', which BipOps does not install."
    exit 1
  fi
  if [ "$(echo "$INFO" | cut -d' ' -f1)" != "$(echo "$REQUESTED" | cut -d' ' -f1)" ]; then
    log "WARNING: this world was made with $(echo "$INFO" | cut -d' ' -f1); the game setting ($(echo "$REQUESTED" | cut -d' ' -f1)) only applies to a new world. Keeping $(echo "$INFO" | cut -d' ' -f1)."
  fi
fi
read -r KEY _ FOLDER GAMEID <<<"$INFO"
if [ ! -f "$LUANTI_GAMES_DIR/$FOLDER/game.conf" ]; then
  log "ERROR: the game $KEY is not installed (see the install log above)."
  exit 1
fi

# Never let an older engine open a world a newer one has run. The engine comes with the
# image, so this covers an image rollback or a restore from a newer server.
WORLD_VERSION=""
[ -f "$DATA/.world-version" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$DATA/.world-version")
if [ "$NEW_WORLD" == false ] && [ -n "$WORLD_VERSION" ] && version_lt "$VERSION" "$WORLD_VERSION"; then
  log "ERROR: Luanti $VERSION is in this image, but this world was last run by Luanti $WORLD_VERSION."
  log "ERROR: An older version must not open it. Use a BipOps image with Luanti $WORLD_VERSION or newer."
  exit 1
fi

# --- Database copies and restore --------------------------------------------------------
copy_stat() { (cd "$COPY_DIR" && stat -c '%n %i %s %Y' -- *.sqlite 2>/dev/null) || true; }
mark_copy() { copy_stat >"$COPY_MARK"; }

if [ -n "$(copy_stat)" ] && [ "$(copy_stat)" != "$(cat "$COPY_MARK" 2>/dev/null)" ]; then
  # Not the copies this script made last: they came from a restore (or by hand).
  ok=true
  for f in "$COPY_DIR"/*.sqlite; do
    python3 -I "$DB_TOOL" check "$f" || ok=false
  done
  if [ "$ok" == true ]; then
    BEFORE=/game/.luanti-world-before-restore
    rm -rf "$BEFORE"
    mkdir -p "$BEFORE"
    for f in "$WORLD"/*.sqlite; do
      [ -f "$f" ] && mv -f "$f" "$BEFORE/"
    done
    rm -f "$WORLD"/*.sqlite-journal "$WORLD"/*.sqlite-wal "$WORLD"/*.sqlite-shm
    for f in "$COPY_DIR"/*.sqlite; do
      cp -p "$f" "$WORLD/$(basename "$f").tmp"
      mv -f "$WORLD/$(basename "$f").tmp" "$WORLD/$(basename "$f")"
    done
    mark_copy
    log "Restored world loaded from the backup (the replaced databases are in $BEFORE)."
  else
    log "WARNING: a database copy in $COPY_DIR fails SQLite's integrity check; keeping the live world."
  fi
else
  # Hard links from the last stop: give the backups their own files again before the server
  # writes to the live ones.
  relinked=false
  for f in "$COPY_DIR"/*.sqlite; do
    [ -f "$f" ] || continue
    live="$WORLD/$(basename "$f")"
    if [ -f "$live" ] && [ "$(stat -c %i "$f")" == "$(stat -c %i "$live")" ]; then
      cp -p "$live" "$f.tmp"
      mv -f "$f.tmp" "$f"
      relinked=true
    fi
  done
  [ "$relinked" == true ] && mark_copy
fi

# --- New world ----------------------------------------------------------------------------
SEED="${LUANTI_SEED//[[:space:]]/}"
if [ -n "$SEED" ] && ! [[ "$SEED" =~ ^-?[0-9]{1,19}$ ]]; then
  # The engine also takes text and hashes it; keep it to plain numbers so a seed is the same
  # one players can type into their own client.
  log "WARNING: seed '$SEED' is not a whole number; using a random seed."
  SEED=""
fi
if [ "$NEW_WORLD" == true ]; then
  # Fixed backends (SQLite for all four), written before the first start so the admin
  # account can exist before anyone can join.
  printf '%s\n' "gameid = $GAMEID" "backend = sqlite3" "player_backend = sqlite3" \
    "auth_backend = sqlite3" "mod_storage_backend = sqlite3" "world_name = world" >"$WORLD/world.mt"
  rm -f "$DATA/.world-version"
  log "Luanti $VERSION, creating a new $KEY world (seed: ${SEED:-random})"
else
  log "Luanti $VERSION, loading the existing $KEY world (game and seed apply to a new world only)"
fi

# --- Admin ----------------------------------------------------------------------------
# Nobody is admin unless LUANTI_ADMIN_NAME is set. The account is created (or its password
# reset) here with LUANTI_ADMIN_PASSWORD before the server starts, so a stranger can never
# claim the admin name by joining first. Without a password the name is not made admin.
ADMIN="$(clean_text "${LUANTI_ADMIN_NAME:-}")"
if [ -n "$ADMIN" ]; then
  if ! [[ "$ADMIN" =~ ^[A-Za-z0-9_-]{1,20}$ ]]; then
    log "WARNING: admin name '$ADMIN' is not a Luanti player name (1-20 letters, digits, - and _); no admin."
    ADMIN=""
  elif [ -z "${LUANTI_ADMIN_PASSWORD:-}" ]; then
    log "WARNING: an admin name needs an admin password (anyone could claim it otherwise); no admin."
    ADMIN=""
  elif ! LUANTI_ADMIN_PASSWORD="$LUANTI_ADMIN_PASSWORD" python3 -I "$DB_TOOL" set-admin "$WORLD/auth.sqlite" "$ADMIN"; then
    log "WARNING: could not write the admin account; no admin."
    ADMIN=""
  else
    log "Admin account '$ADMIN' set with the admin password."
  fi
fi
# The engine stores the admin's privileges in the account, so an admin name that was removed
# or changed keeps them unless they are taken back: reset that account to a new player's
# privileges (interact, shout).
PREV_ADMIN=""
[ -f "$DATA/.bipops-admin" ] && PREV_ADMIN=$(cat "$DATA/.bipops-admin")
if [ -n "$PREV_ADMIN" ] && [ "${PREV_ADMIN,,}" != "${ADMIN,,}" ]; then
  if python3 -I "$DB_TOOL" reset-privs "$WORLD/auth.sqlite" "$PREV_ADMIN"; then
    log "'$PREV_ADMIN' is no longer admin: privileges reset to interact, shout."
  else
    log "WARNING: could not reset the privileges of the former admin '$PREV_ADMIN'."
  fi
fi
printf '%s' "$ADMIN" >"$DATA/.bipops-admin"

# --- WAL mode -------------------------------------------------------------------------
# Only databases that exist: the engine makes its tables only in a file it creates itself
# (an empty file made here aborted a new world with "no such table: entries"). A new world's
# databases are converted at its next start; until then the copy loop skips a big one.
for db in map players auth mod_storage; do
  if [ -s "$WORLD/$db.sqlite" ]; then
    python3 -I "$DB_TOOL" wal "$WORLD/$db.sqlite" || log "WARNING: could not put $db.sqlite in WAL mode."
  fi
done

# --- minetest.conf ----------------------------------------------------------------------
PORT=$(uint "${LUANTI_PORT:-30000}" 30000 1 65535)
PASSWORD="$(clean_text "${LUANTI_PASSWORD:-}")"
{
  echo "# Written by BipOps at every start; changes here are lost."
  echo "server_name = $(clean_text "${LUANTI_SERVER_NAME:-BipOps Luanti Server}")"
  echo "server_description = $(clean_text "${LUANTI_DESCRIPTION:-}")"
  echo "motd = $(clean_text "${LUANTI_MOTD:-}")"
  echo "max_users = $(uint "${LUANTI_MAX_PLAYERS:-16}" 16 1 200)"
  echo "port = $PORT"
  # Players join by address: the public server list would show the inside port.
  echo "server_announce = false"
  echo "enable_damage = $(bool "${LUANTI_DAMAGE:-true}" true)"
  echo "enable_pvp = $(bool "${LUANTI_PVP:-true}" true)"
  echo "creative_mode = $(bool "${LUANTI_CREATIVE:-false}" false)"
  # Join password: new accounts must give it at their first join; it then is their own
  # password (each player can change it). Existing accounts are not affected.
  echo "default_password = $PASSWORD"
  echo "disallow_empty_password = $(bool "${LUANTI_DISALLOW_EMPTY_PASSWORD:-false}" false)"
  [ -n "$ADMIN" ] && echo "name = $ADMIN"
  # Read only when the map is made; the world keeps its seed in map_meta.txt.
  [ "$NEW_WORLD" == true ] && [ -n "$SEED" ] && echo "fixed_map_seed = $SEED"
  true
} >"$CONF.tmp"
chmod 600 "$CONF.tmp"
mv -f "$CONF.tmp" "$CONF"

# The world is opened by this version from now on.
if [ -z "$WORLD_VERSION" ] || version_lt "$WORLD_VERSION" "$VERSION"; then
  echo "$VERSION" >"$DATA/.world-version"
fi

# --- Launch ---------------------------------------------------------------------------
SERVER_PID=""
COPY_PID=""

copy_once() { # <live db>
  local name tmp t0
  name=$(basename "$1")
  tmp="$COPY_DIR/.$name.tmp"
  rm -f "$tmp"
  t0=$(date +%s%3N)
  if python3 -I "$DB_TOOL" copy "$1" "$tmp"; then
    mv -f "$tmp" "$COPY_DIR/$name"
    log "Copied $name for the backup ($(($(stat -c %s "$COPY_DIR/$name") / 1048576)) MB, $(($(date +%s%3N) - t0)) ms)."
    return 0
  fi
  rm -f "$tmp"
  return 1
}

# After a clean exit no journal is left and the databases are complete: hard link them as
# the backup copies. After a crash, take consistent copies with SQLite instead.
final_copy() {
  local f name
  for f in "$WORLD"/*.sqlite; do
    [ -f "$f" ] || continue
    name=$(basename "$f")
    if [ ! -s "$f-journal" ] && [ ! -s "$f-wal" ]; then
      ln -f "$f" "$COPY_DIR/.$name.link" && mv -f "$COPY_DIR/.$name.link" "$COPY_DIR/$name"
    else
      copy_once "$f" || true
    fi
  done
  mark_copy
  log "World copies for the backup updated."
}

stop_server() {
  trap '' TERM INT
  log "Stopping Luanti (the server saves the world on SIGTERM)..."
  [ -n "$COPY_PID" ] && kill -TERM "$COPY_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" 2>/dev/null || true
  [ -n "$COPY_PID" ] && wait "$COPY_PID" 2>/dev/null || true
  final_copy
  exit 0
}
trap stop_server TERM INT

wait_ready() {
  for _ in $(seq 1 1800); do
    [ -f "$READY_FLAG" ] && return 0
    kill -0 "$SERVER_PID" 2>/dev/null || return 1
    sleep 1
  done
  return 1
}

# Copy loop: consistent copies once the server is ready, then every 5 minutes when a
# database changed.
copy_loop() {
  trap 'exit 0' TERM INT
  local last="" now f
  wait_ready || exit 0
  while true; do
    now=$(stat -c '%n %s %Y' "$WORLD"/*.sqlite "$WORLD"/*.sqlite-wal "$WORLD"/*.sqlite-journal 2>/dev/null | tr '\n' ' ')
    if [ "$now" != "$last" ]; then
      for f in "$WORLD"/*.sqlite; do
        [ -f "$f" ] && copy_once "$f"
      done
      mark_copy
      last="$now"
    fi
    sleep 300 &
    wait $! || true
  done
}

# Log filter (mawk -W interactive: plain mawk reads its input in blocks and would hold the
# log back). It ignores TERM, so the server's shutdown lines still reach the log during a stop
# (bip-stop-game TERMs every bipops process); it ends when the server closes its output.
# It masks the join and admin passwords should any line carry them (the server does not print
# them; they are only in minetest.conf, mode 600, never on the command line). It passes every
# line through, and after each join/leave line prints the number
# of players the server lists, as "[bipops] Players online: N" (svc-metrics count_pattern).
# Player names are letters, digits, - and _ only, so the list splits on spaces. The joining
# player is counted once even if listed twice; a leaving player is not counted.
# shellcheck disable=SC2016
FILTER='
function mask(s,   i, k, v) {
  for (k = 1; k <= 2; k++) {
    v = (k == 1) ? ENVIRON["LUANTI_PASSWORD"] : ENVIRON["LUANTI_ADMIN_PASSWORD"]
    if (length(v) < 3) continue
    while ((i = index(s, v)) > 0) s = substr(s, 1, i - 1) "***" substr(s, i + length(v))
  }
  return s
}
{ print mask($0); fflush() }
/: ACTION\[Server\]: [A-Za-z0-9_-]+ (\[[^]]*\] joins game|leaves game|times out)\. List of players:/ {
  line = $0
  sub(/.*: ACTION\[Server\]: /, "", line)
  split(line, w, " ")
  who = w[1]
  joining = (line ~ / joins game\./)
  sub(/.*List of players:[ ]*/, "", line)
  n = split(line, names, " ")
  delete seen
  count = 0
  for (i = 1; i <= n; i++) {
    if (names[i] == "" || (names[i] in seen)) continue
    if (!joining && names[i] == who) continue
    seen[names[i]] = 1
    count++
  }
  if (joining && !(who in seen)) count++
  print "[bipops] Players online: " count
  fflush()
}
/: ACTION\[Main\]: Server for gameid="[^"]*" listening on/ {
  if (!ready) { system("touch " flag); ready = 1 }
}'

rm -f "$READY_FLAG"
log "Players online: 0"
export LUANTI_PASSWORD LUANTI_ADMIN_PASSWORD
ulimit -c 0
# --logfile "": no debug.txt (it grows without limit); everything goes to the container log.
log "+ $ENGINE --config $CONF --world $WORLD --gameid $GAMEID --port $PORT"
"$ENGINE" --config "$CONF" --world "$WORLD" --gameid "$GAMEID" --port "$PORT" --logfile "" \
  > >(trap '' TERM INT; exec mawk -W interactive -v flag="$READY_FLAG" "$FILTER") 2>&1 </dev/null &
SERVER_PID=$!
copy_loop &
COPY_PID=$!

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
log "Players online: 0"
exit "$STATUS"
