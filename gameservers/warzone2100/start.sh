#!/bin/bash
set -e

# Warzone 2100 dedicated host launch script.
# install.sh unpacks the official Ubuntu package into /game/warzone2100.
# The config dir /game/wz2100 holds the host identity, settings, custom maps
# and the generated autohost file (backed up by rsnapshot).
# Port: 2100/TCP (game). The port must be the same inside and outside, because
# the host advertises it to the public lobby.
#
# One process hosts one match and exits with code 0 when the match ends. This
# script then starts a fresh process, which opens a new lobby. A stop request
# sends "shutdown now" over the command interface instead of a signal.

ulimit -c 0
cd /game

WZ_DIR=/game/warzone2100
BIN="$WZ_DIR/usr/bin/warzone2100"
CFG=/game/wz2100
AUTOHOST_FILE=bipops.json
PORT="${WZ2100_PORT:-2100}"

mkdir -p "$CFG/autohost" "$CFG/maps"

# Read a whole number setting, falling back to the default when it is empty or
# out of range.
int_setting() {
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    echo "WARNING: $name='$value' is not a number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$value"
}

# Player count of a map, from the "level <name> / players <n>" entries of the
# built-in maps (mp.wz addon.lev) or of custom map archives in $CFG/maps.
map_players() {
  local map="$1" lev
  lev_players() { awk -v m="$map" '$1 == "level" { l = $2 } $1 == "players" && l == m { print $2; exit }'; }
  lev=$(unzip -p "$WZ_DIR/usr/share/warzone2100/mp.wz" addon.lev 2>/dev/null | tr -d '\r' | lev_players)
  if [ -n "$lev" ]; then
    echo "$lev"
    return
  fi
  local wz
  for wz in "$CFG"/maps/*.wz; do
    [ -f "$wz" ] || continue
    lev=$(unzip -p "$wz" '*.lev' 2>/dev/null | tr -d '\r' | lev_players)
    if [ -n "$lev" ]; then
      echo "$lev"
      return
    fi
  done
}

DEFAULT_MAP=Sk-Rush
MAP="${WZ2100_MAP:-$DEFAULT_MAP}"
MAX_PLAYERS="${WZ2100_MAX_PLAYERS:-}"
if [ -z "$MAX_PLAYERS" ]; then
  MAX_PLAYERS=$(map_players "$MAP")
fi
if ! [[ "$MAX_PLAYERS" =~ ^[0-9]+$ ]] || [ "$MAX_PLAYERS" -lt 2 ] || [ "$MAX_PLAYERS" -gt 10 ]; then
  echo "ERROR: unknown map '$MAP'. Use a built-in map name (see README) or put the map in $CFG/maps and set WZ2100_MAX_PLAYERS."
  exit 1
fi

# The platform passes the server size's player limit. A map with more slots
# than that is not hosted: fall back to the default map instead.
SIZE_LIMIT="${WZ2100_SIZE_MAX_PLAYERS:-}"
if [ -n "$SIZE_LIMIT" ]; then
  if ! [[ "$SIZE_LIMIT" =~ ^[0-9]+$ ]] || [ "$SIZE_LIMIT" -lt 2 ]; then
    echo "WARNING: WZ2100_SIZE_MAX_PLAYERS='$SIZE_LIMIT' is not a number of at least 2; ignoring it" >&2
  elif [ "$MAX_PLAYERS" -gt "$SIZE_LIMIT" ]; then
    echo "Map $MAP has $MAX_PLAYERS slots but this server size allows $SIZE_LIMIT players; hosting the default map $DEFAULT_MAP instead. Pick a larger server size to play $MAP."
    MAP="$DEFAULT_MAP"
    MAX_PLAYERS=$(map_players "$MAP")
  fi
fi

AI_PLAYERS=$(int_setting WZ2100_AI_PLAYERS 0 0 $((MAX_PLAYERS - 1)))
AI_SCRIPT="${WZ2100_AI:-nb_generic.js}"
AI_DIFFICULTY="${WZ2100_AI_DIFFICULTY:-Medium}"
case "$AI_DIFFICULTY" in Easy | Medium | Hard | Insane) ;; *)
  echo "WARNING: WZ2100_AI_DIFFICULTY='$AI_DIFFICULTY' is not Easy, Medium, Hard or Insane; using Medium" >&2
  AI_DIFFICULTY=Medium
  ;;
esac
HUMAN_SLOTS=$((MAX_PLAYERS - AI_PLAYERS))
START_PLAYERS=$(int_setting WZ2100_START_PLAYERS "$HUMAN_SLOTS" 1 "$HUMAN_SLOTS")

# Game name for the public lobby (wzlobby.wz2100.net). Its name filter refuses
# some names with INPUT_VALIDATION_FAILED, and it bans hosts that keep sending
# a refused name. Every name with "Warzone" in it has been refused so far
# ("BipOps Warzone 2100", "BipOps Warzone"); "BipOps Skirmish" was accepted.
# A refused name is recorded in $REJECTED_NAMES and never sent again: the room
# opens under $FALLBACK_NAME instead.
FALLBACK_NAME="BipOps Skirmish"
REJECTED_NAMES="$CFG/lobby-rejected-names"
NAME_FILE=/tmp/wz2100-lobby-name
REQUESTED_NAME="${WZ2100_SERVER_NAME:-$FALLBACK_NAME}"
touch "$REJECTED_NAMES"

name_refused() {
  local name="$1"
  [[ "${name,,}" == *warzone* ]] || grep -qxF -- "$name" "$REJECTED_NAMES"
}

# Prints the name to host under, and explains a substitution in the log.
lobby_name() {
  if ! name_refused "$REQUESTED_NAME"; then
    echo "$REQUESTED_NAME"
    return
  fi
  if [ "$REQUESTED_NAME" != "$FALLBACK_NAME" ] && ! grep -qxF -- "$FALLBACK_NAME" "$REJECTED_NAMES"; then
    local why="it refused this name before"
    [[ "${REQUESTED_NAME,,}" == *warzone* ]] && why="names containing 'Warzone' are refused"
    echo "Lobby name: the public lobby refuses the game name '$REQUESTED_NAME' ($why); listing the game as '$FALLBACK_NAME' instead. Change the Game Name setting to pick your own." >&2
    echo "$FALLBACK_NAME"
    return
  fi
  echo "Lobby name: the public lobby refused '$REQUESTED_NAME' and '$FALLBACK_NAME'; the game is not listed in the public lobby. Players can still join by address. Change the Game Name setting." >&2
  echo "$REQUESTED_NAME"
}

# The autohost file is JSON; jq quotes the name and password safely.
SCAVENGERS=$(int_setting WZ2100_SCAVENGERS 0 0 2)
ALLIANCES=$(int_setting WZ2100_ALLIANCES 0 0 3)
POWER_LEVEL=$(int_setting WZ2100_POWER_LEVEL 1 0 2)
BASES=$(int_setting WZ2100_BASES 1 1 3)
TECH_LEVEL=$(int_setting WZ2100_TECH_LEVEL 1 1 4)
SPEC_SLOTS=$(int_setting WZ2100_SPECTATOR_SLOTS 2 0 10)
write_autohost() {
  jq -n \
    --arg map "$MAP" \
    --argjson maxPlayers "$MAX_PLAYERS" \
    --argjson scavengers "$SCAVENGERS" \
    --argjson alliances "$ALLIANCES" \
    --argjson powerLevel "$POWER_LEVEL" \
    --argjson bases "$BASES" \
    --argjson techLevel "$TECH_LEVEL" \
    --argjson specSlots "$SPEC_SLOTS" \
    --arg name "$1" \
    --arg password "${WZ2100_PASSWORD:-}" \
    --argjson aiPlayers "$AI_PLAYERS" \
    --arg ai "$AI_SCRIPT" \
    --arg difficulty "$AI_DIFFICULTY" \
    '{
      challenge: ({
        map: $map,
        maxPlayers: $maxPlayers,
        scavengers: $scavengers,
        alliances: $alliances,
        powerLevel: $powerLevel,
        bases: $bases,
        name: $name,
        techLevel: $techLevel,
        spectatorHost: true,
        openSpectatorSlots: $specSlots,
        blindMode: "none"
      } + (if $password != "" then {gamePassword: $password} else {} end))
    } + (
      [range($maxPlayers - $aiPlayers; $maxPlayers)
        | {key: "player_\(.)", value: {ai: $ai, difficulty: $difficulty}}]
      | from_entries
    )' >"$CFG/autohost/$AUTOHOST_FILE"
}

ARGS=(
  "--configdir=$CFG"
  "--autohost=$AUTOHOST_FILE"
  "--gameport=$PORT"
  "--startplayers=$START_PLAYERS"
  --headless
  --nosound
  --portmapping=0
  --enablecmdinterface=stdin
  # Slash commands in the lobby chat: admin commands need an admin key below;
  # anyone can use /me to show their own hash and key.
  --enablelobbyslashcmd
)
TIME_LIMIT=$(int_setting WZ2100_GAME_TIME_LIMIT 0 0 100000)
if [ "$TIME_LIMIT" -gt 0 ] && [ "$TIME_LIMIT" -lt 30 ]; then
  # 4.7.0 raises anything shorter to its 30 minute minimum.
  echo "WARNING: WZ2100_GAME_TIME_LIMIT=$TIME_LIMIT is below the game's 30 minute minimum; using 30" >&2
  TIME_LIMIT=30
fi
if [ "$TIME_LIMIT" -gt 0 ]; then
  ARGS+=("--gametimelimit=$TIME_LIMIT")
fi
# Lobby admins, by player hash and/or public key (comma or space separated).
for h in ${WZ2100_ADMIN_HASHES//,/ }; do
  ARGS+=("--addlobbyadminhash=$h")
done
for k in ${WZ2100_ADMIN_PUBLIC_KEYS//,/ }; do
  ARGS+=("--addlobbyadminpublickey=$k")
done

# Reopen the room after a failed lobby listing: the game asks the lobby only
# once, when the room opens, and never retries. Only an empty room that no
# player has joined is reopened (the error arrives right after the room
# opens), at most $RELIST_MAX times in a row; the main loop waits the given
# seconds before it starts the new room.
RELIST_FILE=/tmp/wz2100-relist
RELIST_COUNT=/tmp/wz2100-relist-count
RELIST_MAX="${WZ2100_RELIST_MAX:-3}"
RELIST_DELAY="${WZ2100_RELIST_SECONDS:-60}"
rm -f "$RELIST_FILE" "$RELIST_COUNT"
relist() {
  local delay="$1" why="$2" n
  n=$(cat "$RELIST_COUNT" 2>/dev/null || echo 0)
  if [ "$joined" != "0" ] || [ "$last" != "0" ]; then
    echo "Lobby: $why; not reopening the room because a player is in it."
    return
  fi
  if [ "$n" -ge "$RELIST_MAX" ]; then
    echo "Lobby: $why; already reopened $n times, giving up until the next match. Players can join by address."
    return
  fi
  echo $((n + 1)) >"$RELIST_COUNT"
  echo "$delay" >"$RELIST_FILE"
  echo "Lobby: $why; reopening the empty room in $delay seconds (attempt $((n + 1)) of $RELIST_MAX)."
  echo "shutdown now" >&3
}

# Output filter. It runs with TERM ignored so it still drains the last lines
# after a stop. It:
#  - hides the game password, which readyForJoins echoes as its last field;
#  - turns the room status JSON (players, IPs, keys) into one count line,
#    "Players online: N", printed when the count changes (metrics count_pattern);
#  - decodes the base64 reason of lobby errors and reopens an empty room
#    after a failed listing (see relist below);
#  - drops the harmless "xdg-mime: not found" line.
# A player is any connected human in a player or spectator slot, except the
# host's own spectator seat and players who have left a running match.
filter_output() {
  trap '' TERM INT
  local line json count last="" joined=0 code name
  echo "Players online: 0"
  last=0
  while IFS= read -r line; do
    case "$line" in
    __WZROOMSTATUS__*)
      json="${line#__WZROOMSTATUS__}"
      json="${json%__ENDWZROOMSTATUS__}"
      count=$(jq -r '[(.players // [])[], (.specs // [])[]
        | select(.type == "player" or .type == "spec")
        | select((.host // 0) != 1)
        | select((.status // "") != "left")] | length' <<<"$json" 2>/dev/null) || continue
      if [ -n "$count" ] && [ "$count" != "$last" ]; then
        echo "Players online: $count"
        last="$count"
      fi
      ;;
    "WZEVENT: readyForJoins: "*)
      # WZEVENT: readyForJoins: <conn> <port> <external ip> <password>
      read -r -a f <<<"$line"
      if [ "${#f[@]}" -gt 5 ]; then
        echo "${f[*]:0:5} ****"
      else
        echo "$line"
      fi
      ;;
    "WZEVENT: lobbyerror ("*"): "*)
      # The lobby message is base64; decode it so the reason is readable.
      # INPUT_VALIDATION_FAILED means the lobby rejected the game name, and it
      # bans hosts that keep sending a rejected name.
      echo "$line"
      echo "Lobby error: $(base64 -d <<<"${line##* }" 2>/dev/null | tr -d '\n')"
      code="${line#*lobbyerror (}"
      code="${code%%)*}"
      name=$(cat "$NAME_FILE" 2>/dev/null || true)
      if [ "$code" == "INPUT_VALIDATION_FAILED" ]; then
        echo "Lobby name: the public lobby refused the game name '$name'. The game is not listed; players can join by address only. It will not be sent again."
        grep -qxF -- "$name" "$REJECTED_NAMES" 2>/dev/null || echo "$name" >>"$REJECTED_NAMES"
        if [ "$(lobby_name 2>/dev/null)" != "$name" ]; then
          relist 2 "the game name was refused"
        fi
      else
        relist "$RELIST_DELAY" "the listing failed ($code)"
      fi
      ;;
    "WZEVENT: lobbyid: "*)
      echo "$line"
      echo "Listed in the public lobby as '$(cat "$NAME_FILE" 2>/dev/null)' (lobby game id ${line##* })"
      rm -f "$RELIST_COUNT"
      ;;
    "WZEVENT: player join: "*)
      joined=1
      echo "$line"
      ;;
    *"xdg-mime: not found"*) ;;
    *) echo "$line" ;;
    esac
  done
}

# Command interface: feed stdin from a FIFO so the server never sees EOF and
# this script can send "status" and "shutdown now".
CONSOLE=/tmp/wz2100-console
rm -f "$CONSOLE"
mkfifo "$CONSOLE"
exec 3<>"$CONSOLE"

STOPPING=0
SERVER_PID=""
stop_server() {
  STOPPING=1
  echo "Stopping Warzone 2100 server..."
  echo "shutdown now" >&3 || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" || true
  exit 0
}
trap stop_server TERM INT

# Ask for the room status regularly; the filter turns it into the count line.
(
  while sleep "${WZ2100_STATUS_SECONDS:-30}"; do
    echo "status" >&3
  done
) &
POLL_PID=$!
trap 'kill "$POLL_PID" 2>/dev/null || true' EXIT

echo "Starting Warzone 2100 $(cat "$WZ_DIR/.version" 2>/dev/null) on TCP port $PORT: map $MAP, $MAX_PLAYERS slots ($AI_PLAYERS AI), starts with $START_PLAYERS players"
while true; do
  NAME=$(lobby_name)
  echo "$NAME" >"$NAME_FILE"
  write_autohost "$NAME"
  # s6 and bip-stop-game send SIGTERM to every process. The server inherits
  # TERM/INT as ignored; this script's trap sends "shutdown now" instead.
  (
    trap '' TERM INT
    exec "$BIN" "${ARGS[@]}" <&3
  ) > >(filter_output) 2>&1 &
  SERVER_PID=$!
  set +e
  wait "$SERVER_PID"
  RC=$?
  set -e
  SERVER_PID=""
  if [ "$STOPPING" == "1" ]; then
    exit 0
  fi
  if [ "$RC" -ne 0 ]; then
    echo "Warzone 2100 exited with code $RC"
    exit "$RC"
  fi
  if [ -f "$RELIST_FILE" ]; then
    DELAY=$(cat "$RELIST_FILE")
    rm -f "$RELIST_FILE"
    echo "Reopening the room for the public lobby"
    sleep "$DELAY" &
    wait $! || true
    continue
  fi
  rm -f "$RELIST_COUNT"
  echo "Match ended; opening a new lobby"
  sleep 2
done
