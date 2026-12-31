#!/bin/bash
set -e

# OpenTTD dedicated server launch script.
#
# install.sh puts the official generic Linux build in /game/openttd (replaced as a whole on an
# update) and OpenGFX in the config dir. Layout:
#   /game/openttd-config  openttd.cfg, private.cfg, secrets.cfg, baseset/ (OpenGFX) and the
#                         folders OpenTTD makes in its personal dir (not backed up). With
#                         `-c <dir>/openttd.cfg` OpenTTD uses that dir as its personal dir.
#   /game/openttd-data    save/ (our exit saves + autosave/), .world-version (backupdir)
# /game/openttd-config/save is a symlink to /game/openttd-data/save.
#
# Port: TCP and UDP $OPENTTD_PORT (default 3979), bound to 0.0.0.0. The admin port (TCP 3977)
# only opens with an admin password, which is always written empty, so it never listens.
#
# Console: the server reads commands on stdin (a FIFO here). It checks stdin with select()
# and reads it with fgets(), so when two lines arrive together the second waits in stdio's
# buffer until the next write: every command is sent alone and followed by empty lines (a
# no-op) until its reply is seen.
#
# Stop: OpenTTD exits on SIGTERM WITHOUT saving. It runs with TERM and INT blocked; the trap
# below sends `save bipops-<time>`, waits for "Map successfully saved", then `quit`. The save
# itself is written by a thread after that message, and `quit` waits for the thread.

GAME=/game/openttd
BIN="$GAME/openttd"
CONF=/game/openttd-config
DATA=/game/openttd-data
SAVES="$DATA/save"
RUN=/tmp/openttd-run
FIFO="$RUN/console"
ACKS="$RUN/acks"
INI=/gameservers/openttd/ini-set.py

log() { echo "[bipops] $*"; }

version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}
# One-line text: drop control characters.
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
  if [[ "$v" =~ ^[0-9]{1,10}$ ]] && [ "$((10#$v))" -ge "$3" ] && [ "$((10#$v))" -le "$4" ]; then
    echo "$((10#$v))"
  else
    echo "$2"
  fi
}
# map_bits 512 -> 9; empty for a size OpenTTD has no setting for.
map_bits() {
  case "$1" in
  64) echo 6 ;; 128) echo 7 ;; 256) echo 8 ;; 512) echo 9 ;; 1024) echo 10 ;; 2048) echo 11 ;;
  esac
}

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$BIN" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9A-Za-z.-' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: OpenTTD is not installed in $GAME (see the install log above)."
  exit 1
fi
if ! ls "$CONF"/baseset/opengfx-*.tar >/dev/null 2>&1; then
  log "ERROR: the OpenGFX base graphics are not installed in $CONF/baseset (see the install log above)."
  exit 1
fi

mkdir -p "$CONF" "$SAVES/autosave"
chmod 700 "$CONF" "$DATA"
if [ -d "$CONF/save" ] && [ ! -L "$CONF/save" ]; then
  # Saves from a run without the link: keep them.
  find "$CONF/save" -maxdepth 2 -name '*.sav' -exec mv -n -t "$SAVES" {} + 2>/dev/null || true
  rm -rf "$CONF/save"
fi
ln -sfn "$SAVES" "$CONF/save"

# Never let an older build open a world a newer build has run. install.sh already refuses
# the download; this covers a restore or a manual change.
WORLD_VERSION=""
[ -f "$DATA/.world-version" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$DATA/.world-version")
HAVE_SAVES=$(find "$SAVES" -maxdepth 2 -name '*.sav' -print -quit)
if [ -n "$HAVE_SAVES" ] && [ -n "$WORLD_VERSION" ] && version_lt "$VERSION" "$WORLD_VERSION"; then
  log "ERROR: OpenTTD $VERSION is installed, but this world was last run by OpenTTD $WORLD_VERSION."
  log "ERROR: An older version must not open it. Set the OpenTTD version to stable or $WORLD_VERSION or newer."
  exit 1
fi

# --- Pick the newest good save -------------------------------------------------------------
# Our exit saves and the autosaves are written in place, so a crash or a KILL during a save
# can leave a cut file. `openttd -q` reads a whole save and fails on a damaged one: such files
# are moved to $DATA/broken (newest 3 kept) and the next newest is tried. A restore replaces
# the whole save dir, so the restored snapshot's newest save wins over local autosaves.
LOAD=""
QDIR=$(mktemp -d /tmp/openttd-check.XXXXXX)
while IFS= read -r -d '' entry; do
  f="${entry#* }"
  if (cd "$GAME" && HOME="$QDIR" timeout 120 "$BIN" -q "$f" -c "$QDIR/openttd.cfg" >"$QDIR/out" 2>&1); then
    LOAD="$f"
    break
  fi
  log "WARNING: $(basename "$f") cannot be read ($(tail -n 1 "$QDIR/out" | tr -d '\000-\037')); moving it to $DATA/broken."
  mkdir -p "$DATA/broken"
  mv -f "$f" "$DATA/broken/$(date -u +%Y%m%d-%H%M%S)-$(basename "$f")"
done < <(find "$SAVES" -maxdepth 2 -name '*.sav' -type f -printf '%T@ %p\0' | sort -z -r -n)
rm -rf "$QDIR"
if [ -d "$DATA/broken" ]; then
  find "$DATA/broken" -maxdepth 1 -type f -printf '%T@ %p\n' | sort -r -n | tail -n +4 | cut -d' ' -f2- | xargs -r rm -f --
fi

# --- Settings -----------------------------------------------------------------------------
PORT=$(uint "${OPENTTD_PORT:-3979}" 3979 1 65535)
SERVER_NAME=$(clean_text "${OPENTTD_SERVER_NAME:-BipOps OpenTTD Server}")
[ -n "${SERVER_NAME// /}" ] || SERVER_NAME="BipOps OpenTTD Server"
PASSWORD=$(clean_text "${OPENTTD_PASSWORD:-}")
MAX_CLIENTS=$(uint "${OPENTTD_MAX_CLIENTS:-25}" 25 2 255)
MAX_COMPANIES=$(uint "${OPENTTD_MAX_COMPANIES:-15}" 15 1 15)
# Pause while no client plays in a company (spectators do not count).
if [ "$(bool "${OPENTTD_PAUSE_WHEN_EMPTY:-true}" true)" == "true" ]; then MIN_ACTIVE=1; else MIN_ACTIVE=0; fi
if [ "$(bool "${OPENTTD_PUBLIC:-false}" false)" == "true" ]; then GAME_TYPE=public; else GAME_TYPE=local; fi

# New maps only (a save keeps its own map and these settings).
SIZE="${OPENTTD_MAP_SIZE:-256x256}"
SIZE="${SIZE,,}"
SIZE="${SIZE//[[:space:]]/}"
[[ "$SIZE" == *x* ]] || SIZE="${SIZE}x${SIZE}"
MAP_X=$(map_bits "${SIZE%%x*}")
MAP_Y=$(map_bits "${SIZE#*x}")
if [ -z "$MAP_X" ] || [ -z "$MAP_Y" ] || [ "$MAP_X" -gt 11 ] || [ "$MAP_Y" -gt 11 ]; then
  log "WARNING: map size '${OPENTTD_MAP_SIZE}' is not one of 64, 128, 256, 512, 1024, 2048 (or WxH of those); using 256x256."
  MAP_X=8 MAP_Y=8
fi
case "${OPENTTD_CLIMATE,,}" in
"" | temperate) CLIMATE=temperate ;;
arctic | sub-arctic | subarctic) CLIMATE=arctic ;;
tropic | tropical | sub-tropical | subtropical) CLIMATE=tropic ;;
toyland) CLIMATE=toyland ;;
*)
  log "WARNING: unknown climate '$OPENTTD_CLIMATE'; using temperate."
  CLIMATE=temperate
  ;;
esac
START_YEAR=$(uint "${OPENTTD_START_YEAR:-1950}" 1950 1 5000000)
SEED="${OPENTTD_SEED//[[:space:]]/}"
if [ -n "$SEED" ] && ! { [[ "$SEED" =~ ^[0-9]{1,10}$ ]] && [ "$((10#$SEED))" -le 4294967295 ]; }; then
  log "WARNING: seed '$SEED' is not a number from 0 to 4294967295; using a random seed."
  SEED=""
fi
INFLATION=$(bool "${OPENTTD_INFLATION:-false}" false)

# Applied to every map (also a loaded one) over the console after the load.
case "${OPENTTD_BREAKDOWNS,,}" in
none | off | 0) BREAKDOWNS=0 ;;
"" | reduced | 1) BREAKDOWNS=1 ;;
normal | 2) BREAKDOWNS=2 ;;
*)
  log "WARNING: unknown breakdowns '$OPENTTD_BREAKDOWNS'; using reduced."
  BREAKDOWNS=1
  ;;
esac
DISASTERS=$(bool "${OPENTTD_DISASTERS:-false}" false)

# --- Config files, set at every start; other keys stay as the server wrote them ----------
python3 -I "$INI" "$CONF/openttd.cfg" \
  network server_port "$PORT" \
  network server_admin_port 3977 \
  network server_game_type "$GAME_TYPE" \
  network max_clients "$MAX_CLIENTS" \
  network max_companies "$MAX_COMPANIES" \
  network min_active_clients "$MIN_ACTIVE" \
  network restart_game_year 0 \
  network restart_hours 0 \
  network reload_cfg false \
  gui autosave_interval 5 \
  gui max_num_autosaves 6 \
  gui keep_all_autosave false \
  gui autosave_on_exit false \
  gui threaded_saves true \
  game_creation map_x "$MAP_X" \
  game_creation map_y "$MAP_Y" \
  game_creation landscape "$CLIMATE" \
  game_creation starting_year "$START_YEAR" \
  difficulty max_no_competitors 0 \
  difficulty vehicle_breakdowns "$BREAKDOWNS" \
  difficulty disasters "$DISASTERS" \
  economy inflation "$INFLATION"
# OpenTTD reads private.cfg and secrets.cfg only when openttd.cfg carries an ini_version
# (IniFileVersion::PrivateSecrets and later). A first start has no such file, so OpenTTD reads
# every setting from openttd.cfg, as for a pre-split config, and moves the private and secret
# ones into their own files when it writes the configs at exit. Write them there too then.
PRIVATE_CFG="$CONF/private.cfg"
SECRETS_CFG="$CONF/secrets.cfg"
if ! grep -q '^ini_version *= *[1-9]' "$CONF/openttd.cfg" 2>/dev/null; then
  PRIVATE_CFG="$CONF/openttd.cfg"
  SECRETS_CFG="$CONF/openttd.cfg"
fi
python3 -I "$INI" "$PRIVATE_CFG" \
  network server_name "$SERVER_NAME" \
  network client_name "$SERVER_NAME" \
  network participate_survey no
python3 -I "$INI" "$SECRETS_CFG" \
  network server_password "$PASSWORD" \
  network rcon_password "" \
  network admin_password ""
chmod 600 "$CONF"/*.cfg

ARGS=(-D "0.0.0.0:$PORT" -c "$CONF/openttd.cfg")
if [ -n "$LOAD" ]; then
  log "OpenTTD $VERSION, loading $(basename "$LOAD") ($(date -u -r "$LOAD" '+%Y-%m-%d %H:%M:%S UTC'))"
  ARGS+=(-g "$LOAD")
  NEW_MAP=false
else
  log "OpenTTD $VERSION, creating a new map: $((1 << MAP_X))x$((1 << MAP_Y)) $CLIMATE, start year $START_YEAR, seed ${SEED:-random}, inflation $INFLATION"
  [ -n "$SEED" ] && ARGS+=(-G "$SEED")
  NEW_MAP=true
fi
log "Server: port $PORT, $GAME_TYPE, max $MAX_CLIENTS clients / $MAX_COMPANIES companies, password $([ -n "$PASSWORD" ] && echo set || echo none), pause when empty $([ "$MIN_ACTIVE" == 1 ] && echo on || echo off), breakdowns $BREAKDOWNS, disasters $DISASTERS"

# The world is saved by this version from now on.
if [ -z "$WORLD_VERSION" ] || version_lt "$WORLD_VERSION" "$VERSION"; then
  echo "$VERSION" >"$DATA/.world-version"
fi

# --- Console ----------------------------------------------------------------------------------
rm -rf "$RUN"
mkdir -p "$RUN"
chmod 700 "$RUN"
mkfifo "$FIFO"
: >"$ACKS"
exec 3<>"$FIFO"

ack_count() { wc -l <"$ACKS"; }
# console TIMEOUT KIND COMMAND: send COMMAND alone, then nudge with empty lines until an
# acknowledgement line starting with KIND is written by the output filter (or TIMEOUT s).
console() {
  local deadline before
  before=$(ack_count)
  printf '%s\n' "$3" >&3
  deadline=$(($(date +%s) + $1))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    sleep 0.5
    if tail -n +"$((before + 1))" "$ACKS" | grep -q "^$2"; then
      LAST_ACK=$(tail -n +"$((before + 1))" "$ACKS" | grep "^$2" | tail -n 1)
      return 0
    fi
    printf '\n' >&3
  done
  return 1
}
# set_setting NAME VALUE: set on the running game, then read it back (the reply is logged).
# A set prints nothing on success, so only the read-back is waited for (the nudges flush
# both lines).
set_setting() {
  printf 'setting %s %s\n' "$1" "$2" >&3
  sleep 0.2
  console 10 setting "setting $1" || log "WARNING: no reply to 'setting $1'."
}

# Manager: waits until the game answers (the map is generated or loaded and the server takes
# clients), applies the per-map settings, saves a new map once, prints the ready line, then
# asks for server_info every 30 s for the player count.
(
  trap 'exit 0' TERM INT
  # Resent every few seconds: a command read before the console exists may get no reply.
  # While a map is generated or loaded, the queued lines are answered afterwards.
  until console 5 info "server_info" && [ "$LAST_ACK" == "info" ]; do sleep 1; done
  set_setting difficulty.vehicle_breakdowns "$BREAKDOWNS"
  set_setting difficulty.disasters "$([ "$DISASTERS" == true ] && echo on || echo off)"
  set_setting difficulty.max_no_competitors 0
  if [ "$NEW_MAP" == "true" ]; then
    console 60 saved "save bipops-$(date -u +%Y%m%d-%H%M%S)" || log "WARNING: the first save of the new map was not confirmed."
  fi
  log "OpenTTD server ready: map loaded, players can join on port $PORT"
  while sleep 30; do
    console 20 info "server_info" || true
  done
) &
MANAGER_PID=$!

SERVER_PID=""
stop_server() {
  trap '' TERM INT
  log "Stop requested: saving the map..."
  kill "$MANAGER_PID" 2>/dev/null || true
  wait "$MANAGER_PID" 2>/dev/null || true
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    if console 15 'save' "save bipops-$(date -u +%Y%m%d-%H%M%S)" && [ "$LAST_ACK" == "saved" ]; then
      log "Save started; quitting (the server exits when the save is written)."
    else
      log "WARNING: the stop save was not confirmed; the newest autosave will be loaded next time."
    fi
    printf 'quit\n' >&3
    while kill -0 "$SERVER_PID" 2>/dev/null; do
      sleep 0.5
      printf '\n' >&3 2>/dev/null || true
    done
  fi
  wait "$SERVER_PID" 2>/dev/null || true
  # Keep our newest 3 exit saves (autosaves rotate on their own: max_num_autosaves).
  find "$SAVES" -maxdepth 1 -name 'bipops-*.sav' -printf '%T@ %p\n' | sort -r -n | tail -n +4 | cut -d' ' -f2- | xargs -r rm -f --
  log "OpenTTD stopped."
  exit 0
}
trap stop_server TERM INT

ulimit -c 0
cd "$GAME"
log "+ openttd ${ARGS[*]}"
# TERM and INT blocked (survives exec): OpenTTD would quit on them without a save. The output
# filter ignores them so the stop lines still reach the log. It hides the server_info replies
# the manager asks for and turns them into "[bipops] Players online: N" (on change, and every
# 20th poll), writes the acknowledgements for console(), and passes every other line. Player
# chat and join lines start with U+200E, so no player text can start a line with "[bipops]".
# A function that execs, so its background pid is the server's, and bash's job report after
# a crash ("Killed ...") names the function instead of printing this whole pipeline.
run_openttd() {
  exec perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
    "$BIN" "${ARGS[@]}" <&3 \
  > >(trap "" TERM INT; exec awk -W interactive -v acks="$ACKS" '
    function ack(kind) { print kind >> acks; fflush(acks) }
    BEGIN { last = -1; polls = 0; code = "" }
    /^Invite code: / {
      if ($3 != code) { code = $3; if (code != "") { print "[bipops] Invite code: " code; fflush() } }
      next
    }
    /^Current\/maximum clients: / {
      split($3, a, "/"); n = a[1] + 0
      if (n != last || polls % 20 == 0) { print "[bipops] Players online: " n; fflush() }
      last = n; polls++
      next
    }
    /^Current\/maximum companies: / { next }
    /^Current spectators: / { ack("info"); next }
    /^Command .server_info. not found\.$/ { ack("info-notready"); next }
    /^Current value for / { print; fflush(); ack("setting"); next }
    /^This command\/variable is not available/ { print; fflush(); next }
    /^Map successfully saved to / { print; fflush(); ack("saved"); next }
    /^Saving map failed\.$/ { print; fflush(); ack("save-failed"); next }
    { print; fflush() }
  ') 2>&1
}
run_openttd &
SERVER_PID=$!
set +e
wait "$SERVER_PID"
RC=$?
# A trapped TERM interrupts wait: stop_server exits from the trap.
kill "$MANAGER_PID" 2>/dev/null
log "OpenTTD exited on its own (code $RC)."
exit "$RC"
