#!/bin/bash
set -e

# Mindustry dedicated server launch script.
#
# install.sh puts the official server-release.jar in /game/mindustry (replaced as a whole on an
# update). Java comes from devbox (devbox.json, like Minecraft). Layout:
#   /game/mindustry-data          the server's working dir and the backupdir
#     config/settings.bin         server settings, admins, bans (the server's own binary file)
#     config/saves/               our exit saves (bipops-*.msav) and the autosaves (auto_*.msav)
#     .world-version              the newest build that ran this world
#
# Port: TCP and UDP $MINDUSTRY_PORT (default 6567). The socket console (socketInput, TCP 6859)
# is switched off at every start. LAN discovery answers on the same UDP port.
#
# Console: the server reads commands from stdin (a FIFO here), one per line; a comma has no
# meaning there (only start arguments are split at commas, and none are used). Free text (server
# name, description, message of the day) never goes on a command line: it is written to files in
# a private run dir and read from there by a one-line `js` call, so no value can start another
# command or put a line of its own into the log.
#
# Stop: Mindustry exits on SIGTERM WITHOUT saving (exit 143, no output). Java runs with TERM and
# INT blocked and -Xrs (the JVM then installs no handler that would unblock them); the trap below
# sends `save bipops-<time>`, waits for "Saved to ...", then `exit`.
#
# Player count: every 30 s the manager asks `js "bipops-n-<nonce> " + Groups.player.size()`. The
# nonce is random per launch and only in this script and the filter's environment, so no player
# text can fake the reply; the filter turns it into "[bipops] Players online: N".

GAME=/game/mindustry
JAR="$GAME/server-release.jar"
DATA=/game/mindustry-data
CONF="$DATA/config"
SAVES="$CONF/saves"
RUN=/tmp/mindustry-run
FIFO="$RUN/console"
ACKS="$RUN/acks"

# Built-in maps by console name. PvP maps have two or more teams with cores and no enemy spawn;
# the others have enemy spawn points and one player core (no built-in map has enemy cores for
# attack mode, so attack is not offered).
SURVIVAL_MAPS="Ancient_Caldera Archipelago Debris_Field Domain Fork Fortress Islands Labyrinth Maze Molten_Lake Mud_Flats Shattered Tendrils Triad Wasteland"
PVP_MAPS="Glacier Passage Veins"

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
# canon_map NAME: the console name of a built-in map ("molten lake" -> Molten_Lake), or empty.
canon_map() {
  local want m
  want="${1,,}"
  want="${want// /_}"
  for m in $SURVIVAL_MAPS $PVP_MAPS; do
    [ "${m,,}" == "$want" ] && echo "$m" && return 0
  done
  return 0
}
pick_random() {
  local -a list
  read -r -a list <<<"$1"
  echo "${list[$((RANDOM % ${#list[@]}))]}"
}

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -s "$JAR" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9.' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: Mindustry is not installed in $GAME (see the install log above)."
  exit 1
fi
if ! command -v java >/dev/null 2>&1; then
  log "ERROR: java is not on PATH (devbox did not install it; see the update-game log)."
  exit 1
fi

mkdir -p "$SAVES"
chmod 700 "$DATA"
# The server's own log files: off (logging false below); remove what a first boot wrote.
rm -rf "$CONF/logs"

# Never let an older build open a world a newer build has run. install.sh already refuses
# the download; this covers a restore or a manual change.
WORLD_VERSION=""
[ -f "$DATA/.world-version" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$DATA/.world-version")
if [ -n "$WORLD_VERSION" ] && version_lt "$VERSION" "$WORLD_VERSION" &&
  [ -n "$(find "$SAVES" -maxdepth 1 -name '*.msav' -print -quit)" ]; then
  log "ERROR: Mindustry build $VERSION is installed, but this world was last run by build $WORLD_VERSION."
  log "ERROR: An older build must not open it. Set the Mindustry version to stable or $WORLD_VERSION or newer."
  exit 1
fi

# --- Settings ---------------------------------------------------------------------------
PORT=$(uint "${MINDUSTRY_PORT:-6567}" 6567 1 65535)
SERVER_NAME=$(clean_text "${MINDUSTRY_SERVER_NAME:-BipOps Mindustry Server}")
[ -n "${SERVER_NAME// /}" ] || SERVER_NAME="BipOps Mindustry Server"
# The game shows at most 100 characters of the description.
DESCRIPTION=$(clean_text "${MINDUSTRY_DESCRIPTION:-}" | cut -c1-100)
[ -n "${DESCRIPTION// /}" ] || DESCRIPTION="off"
# The message of the day may have line breaks, written as \n.
MOTD=$(clean_text "${MINDUSTRY_MOTD:-}")
[ -n "${MOTD// /}" ] || MOTD="off"
MAX_PLAYERS=$(uint "${MINDUSTRY_MAX_PLAYERS:-16}" 16 1 100)
PAUSE_WHEN_EMPTY=$(bool "${MINDUSTRY_PAUSE_WHEN_EMPTY:-true}" true)
VOTEKICK=$(bool "${MINDUSTRY_VOTEKICK:-true}" true)
case "${MINDUSTRY_MODE,,}" in
"" | survival) MODE=survival ;;
sandbox) MODE=sandbox ;;
pvp) MODE=pvp ;;
*)
  log "WARNING: unknown game mode '$MINDUSTRY_MODE' (survival, sandbox or pvp); using survival."
  MODE=survival
  ;;
esac
if [ "$MODE" == pvp ]; then MODE_MAPS="$PVP_MAPS"; else MODE_MAPS="$SURVIVAL_MAPS"; fi
REQ_MAP="${MINDUSTRY_MAP:-random}"
REQ_MAP="$(clean_text "$REQ_MAP")"
if [ -z "${REQ_MAP// /}" ] || [ "${REQ_MAP,,}" == random ]; then
  MAP=$(pick_random "$MODE_MAPS")
else
  MAP=$(canon_map "$REQ_MAP")
  if [ -z "$MAP" ]; then
    log "WARNING: '$REQ_MAP' is not a built-in map; using a random $MODE map."
    MAP=$(pick_random "$MODE_MAPS")
  elif [[ " $MODE_MAPS " != *" $MAP "* ]]; then
    log "WARNING: $MAP cannot be played in $MODE mode; using a random $MODE map."
    MAP=$(pick_random "$MODE_MAPS")
  fi
fi
case "${MINDUSTRY_MAP_ROTATION,,}" in
"" | random) ROTATION=random ;;
same) ROTATION=same ;;
*)
  log "WARNING: unknown map rotation '$MINDUSTRY_MAP_ROTATION' (random or same); using random."
  ROTATION=random
  ;;
esac
# Admins by player ID (the 24-character ID the server logs on connect).
ADMIN_IDS=""
for id in ${MINDUSTRY_ADMIN_IDS//,/ }; do
  if [[ "$id" =~ ^[A-Za-z0-9+/]{22}==$ ]]; then
    ADMIN_IDS+="$id"$'\n'
  else
    log "WARNING: ignoring admin ID '$(clean_text "$id" | cut -c1-40)' (expected 24 characters ending in ==, as logged on connect)."
  fi
done

# --- Pick the newest good save -------------------------------------------------------------
# Our exit saves and the autosaves; *-backup.msav are the server's own copy of a slot's previous
# version (it falls back to it when a slot cannot be read). A restore replaces the whole
# backupdir, so the restored snapshot's newest save wins over local autosaves.
CANDIDATES=()
while IFS= read -r -d '' entry; do
  CANDIDATES+=("${entry#* }")
done < <(find "$SAVES" -maxdepth 1 -type f -name '*.msav' ! -name '*-backup.msav' -printf '%T@ %p\0' | sort -z -r -n)

# --- Run dir: console FIFO, acknowledgements, values for js -----------------------------------
rm -rf "$RUN"
mkdir -p "$RUN"
chmod 700 "$RUN"
mkfifo "$FIFO"
: >"$ACKS"
printf '%s' "$SERVER_NAME" >"$RUN/name"
printf '%s' "$DESCRIPTION" >"$RUN/desc"
# \n in the message of the day is a line break in the game.
printf '%s' "${MOTD//\\n/$'\n'}" >"$RUN/motd"
printf '%s' "$ADMIN_IDS" >"$RUN/admins"
NONCE=$(od -An -N8 -tx1 /dev/urandom | tr -dc '0-9a-f')
export BIPOPS_NONCE="$NONCE"
exec 3<>"$FIFO"

ack_count() { wc -l <"$ACKS"; }
# console TIMEOUT KIND COMMAND: send COMMAND, wait until the output filter writes an
# acknowledgement starting with KIND (or TIMEOUT s). The matching line is in LAST_ACK.
console() {
  local deadline before
  before=$(ack_count)
  printf '%s\n' "$3" >&3
  deadline=$(($(date +%s) + $1))
  while [ "$(date +%s)" -lt "$deadline" ]; do
    sleep 0.3
    if tail -n +"$((before + 1))" "$ACKS" | grep -q "^$2"; then
      LAST_ACK=$(tail -n +"$((before + 1))" "$ACKS" | grep "^$2" | tail -n 1)
      return 0
    fi
  done
  return 1
}
# jsok TIMEOUT TAG SCRIPT: run a js statement list and wait for its "ok TAG" acknowledgement.
jsok() {
  console "$1" "ok $2" "js $3; \"bipops-ok-$NONCE $2\""
}
# The pvp maps by file name, for the "same" rotation.
JS_PVP='["veins","glacier","passage"]'
JS_FILE() { echo "Core.files.absolute(\"$RUN/$1\").readString()"; }

# Manager: applies the settings, loads the newest good save or hosts a new map, prints the ready
# line, then asks for the player count every 30 s.
(
  trap 'exit 0' TERM INT
  # Settings the server keeps in settings.bin, set at every start. The first line waits for the
  # console (it reads stdin once the server has loaded).
  until jsok 10 boot '1'; do :; done
  printf '%s\n' \
    "config port $PORT" \
    "config socketInput false" \
    "config autoUpdate false" \
    "config logging false" \
    "config allowCustomClients false" \
    "config whitelist false" \
    "config showConnectMessages true" \
    "config autosave true" \
    "config autosaveSpacing 300" \
    "config autosaveAmount 6" \
    "config autoPause $PAUSE_WHEN_EMPTY" \
    "config enableVotekick $VOTEKICK" \
    "playerlimit $MAX_PLAYERS" \
    "shuffle builtin" >&3
  jsok 30 settings "Administration.Config.serverName.set($(JS_FILE name)); Administration.Config.desc.set($(JS_FILE desc)); Administration.Config.motd.set($(JS_FILE motd)); Core.settings.forceSave()" ||
    log "WARNING: the server name, description and message of the day were not confirmed."
  # Admins: exactly the listed IDs. Others lose admin now, and with it their stored key. The game
  # ties admin to the ID and the player's per-server key (every server a player joined knows the
  # ID, only this one knows the key). A listed ID without admin takes the key it brings at its
  # first join; after that only the same ID with that key is admin (the game checks it at
  # connect), also after a restart or a restore, until the ID is taken off the list.
  jsok 30 admins "var ids = $(JS_FILE admins).split(\"\\n\").filter(s => s.length > 0); Vars.netServer.admins.getAdmins().copy().each(i => { if(ids.indexOf(i.id) < 0) Vars.netServer.admins.unAdminPlayer(i.id); }); Events.on(EventType.PlayerJoin, e => { var id = e.player.uuid(); if(ids.indexOf(id) >= 0 && !Vars.netServer.admins.getInfo(id).admin){ Vars.netServer.admins.adminPlayer(id, e.player.usid()); e.player.admin = true; Packages.arc.util.Log.info(\"[bipops] Admin key stored for listed ID \" + id + \" at its first join.\"); } }); Vars.netServer.admins.forceSave()" ||
    log "WARNING: the admin list was not confirmed."

  LOADED=""
  for f in "${CANDIDATES[@]}"; do
    slot=$(basename "$f" .msav)
    if console 120 load "load $slot" && [ "$LAST_ACK" == "load ok" ]; then
      LOADED="$f"
      break
    fi
    log "WARNING: $slot.msav cannot be loaded (${LAST_ACK:-no reply}); moving it to $DATA/broken."
    mkdir -p "$DATA/broken"
    mv -f "$f" "$DATA/broken/$(date -u +%Y%m%d-%H%M%S)-$slot.msav"
    LAST_ACK=""
  done
  if [ -d "$DATA/broken" ]; then
    find "$DATA/broken" -maxdepth 1 -type f -printf '%T@ %p\n' | sort -r -n | tail -n +4 | cut -d' ' -f2- | xargs -r rm -f --
  fi
  if [ -n "$LOADED" ]; then
    log "Loaded $(basename "$LOADED") ($(date -u -r "$LOADED" '+%Y-%m-%d %H:%M:%S UTC'))"
  else
    log "No save to load: hosting a new $MODE game on $MAP."
    if ! console 120 host "host $MAP $MODE" || [ "$LAST_ACK" != "host ok" ]; then
      log "ERROR: hosting $MAP failed (${LAST_ACK:-no reply}); stopping the server."
      printf 'exit\n' >&3
      exit 1
    fi
  fi
  # Mode and rotation for the next map after a game over (a loaded save keeps its own rules).
  if [ "$ROTATION" == same ]; then
    PROVIDER="(mode, prev) => (prev != null && (($JS_PVP.indexOf(prev.file.nameWithoutExtension()) >= 0) == (mode == Gamemode.pvp))) ? prev : Vars.maps.getShuffleMode().next(mode, prev)"
  else
    PROVIDER="null"
  fi
  jsok 30 rotation "Packages.mindustry.server.ServerControl.instance.lastMode = Gamemode.$MODE; Core.settings.put(\"lastServerMode\", \"$MODE\"); Vars.maps.setMapProvider($PROVIDER)" ||
    log "WARNING: the mode and map rotation were not confirmed."
  # Players can join once the server is open.
  until console 10 open "js \"bipops-open-$NONCE \" + Vars.net.server()" && [ "$LAST_ACK" == "open true" ]; do sleep 1; done
  if [ -z "$LOADED" ]; then
    console 60 saved "save bipops-$(date -u +%Y%m%d-%H%M%S)" || log "WARNING: the first save of the new map was not confirmed."
  fi
  # The world is saved by this build from now on.
  if [ -z "$WORLD_VERSION" ] || version_lt "$WORLD_VERSION" "$VERSION"; then
    echo "$VERSION" >"$DATA/.world-version"
  fi
  log "Mindustry server ready: players can join on port $PORT"
  while sleep 30; do
    console 20 count "js \"bipops-n-$NONCE \" + Groups.player.size()" || true
  done
) &
MANAGER_PID=$!

SERVER_PID=""
stop_server() {
  trap '' TERM INT
  log "Stop requested: saving the game..."
  kill "$MANAGER_PID" 2>/dev/null || true
  wait "$MANAGER_PID" 2>/dev/null || true
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    jsok 5 flush "Core.settings.forceSave(); Vars.netServer.admins.forceSave()" || true
    if console 20 'save' "save bipops-$(date -u +%Y%m%d-%H%M%S)" && [ "$LAST_ACK" == "saved" ]; then
      log "Game saved; exiting."
    else
      log "WARNING: the stop save was not confirmed (${LAST_ACK:-no reply}); the newest autosave will be loaded next time."
    fi
    printf 'exit\n' >&3
    for _ in $(seq 1 40); do
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.25
    done
    # The game is saved; a JVM that hangs in its exit is ended.
    kill -KILL "$SERVER_PID" 2>/dev/null || true
  fi
  wait "$SERVER_PID" 2>/dev/null || true
  # Keep our newest 3 exit saves (autosaves rotate on their own: autosaveAmount).
  find "$SAVES" -maxdepth 1 -name 'bipops-*.msav' ! -name '*-backup.msav' -printf '%T@ %p\n' | sort -r -n | tail -n +4 | cut -d' ' -f2- |
    while IFS= read -r f; do rm -f -- "$f" "$f-backup.msav"; done
  log "Mindustry stopped."
  exit 0
}
trap stop_server TERM INT

ulimit -c 0
cd "$DATA"
# Heap: 75% of the container's memory limit (the JVM reads the cgroup limit).
JAVA_OPTS=(-Xrs -XX:MaxRAMPercentage=75.0 -XX:+UseG1GC --enable-native-access=ALL-UNNAMED -Dorg.jline.terminal.dumb=true)
if [ -n "${MINDUSTRY_JAVA_ARGS:-}" ]; then
  read -r -a JAVA_OPTS <<<"$MINDUSTRY_JAVA_ARGS"
fi
log "Mindustry build $VERSION ($(java -version 2>&1 | head -n 1)); ${#CANDIDATES[@]} save(s); port $PORT, max $MAX_PLAYERS players, mode $MODE, new-game map $MAP, rotation $ROTATION, pause when empty $PAUSE_WHEN_EMPTY, vote kick $VOTEKICK, admins $(grep -c . "$RUN/admins" || true)"
log "+ java ${JAVA_OPTS[*]} -jar $JAR"
# TERM and INT blocked (survives exec; -Xrs keeps the JVM from unblocking them): the server
# would quit on them without a save. The output filter ignores them so the stop lines still
# reach the log. It strips the colour codes, drops the JVM's console warnings, hides the
# manager's js replies (turning the count into "[bipops] Players online: N" on change and every
# 20th poll) and writes the acknowledgements for console(). Every server line starts with its
# "[MM-dd-yyyy HH:mm:ss]" stamp, and player names and chat cannot contain a line break, so no
# player text can start a line with "[bipops]".
# A function that execs, so its background pid is the server's.
run_mindustry() {
  exec perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
    java "${JAVA_OPTS[@]}" -jar "$JAR" <&3 \
  > >(trap "" TERM INT; exec awk -v acks="$ACKS" '
    function ack(kind) { print kind >> acks; fflush(acks) }
    BEGIN { n = ENVIRON["BIPOPS_NONCE"]; last = -1; polls = 0 }
    { gsub(/\033\[[0-9;]*m/, "") }
    /^WARNING: Unable to create a system terminal/ || / org\.jline\.utils\.Log logr$/ { next }
    {
      # Text after "[date time] [I] ".
      t = $0
      if (!sub(/^\[[0-9-]+ [0-9:]+\] \[[DIWE]\] /, "", t)) t = ""
    }
    t == "bipops-ok-" n " boot" { ack("ok boot"); next }
    index(t, "bipops-ok-" n " ") == 1 { ack("ok " substr(t, length("bipops-ok-" n " ") + 1)); next }
    index(t, "bipops-open-" n " ") == 1 { ack("open " substr(t, length("bipops-open-" n " ") + 1)); next }
    index(t, "bipops-n-" n " ") == 1 {
      c = substr(t, length("bipops-n-" n " ") + 1) + 0
      if (c != last || polls % 20 == 0) { print "[bipops] Players online: " c; fflush() }
      last = c; polls++
      ack("count")
      next
    }
    # js errors from the manager (never expected) are shown and end the wait.
    index(t, "EcmaError") == 1 || index(t, "EvaluatorException") == 1 { print; fflush(); ack("js-error"); next }
    t == "Save loaded." { print; fflush(); ack("load ok"); next }
    t == "No (valid) save data found for slot." || t == "Failed to load save. Outdated or corrupt file." { print; fflush(); ack("load failed: " t); next }
    t == "Map loaded." { print; fflush(); ack("host ok"); next }
    t ~ /^No map with name .* found\.$/ || t ~ /^No gamemode .* found\.$/ { print; fflush(); ack("host failed: " t); next }
    t ~ /^Saved to config\/saves\/bipops-[0-9-]+\.msav\.$/ { print; fflush(); ack("saved"); next }
    { print; fflush() }
  ') 2>&1
}
run_mindustry &
SERVER_PID=$!
set +e
wait "$SERVER_PID"
RC=$?
# A trapped TERM interrupts wait: stop_server exits from the trap.
kill "$MANAGER_PID" 2>/dev/null
log "Mindustry exited on its own (code $RC)."
exit "$RC"
