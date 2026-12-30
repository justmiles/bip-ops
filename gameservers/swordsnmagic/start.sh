#!/bin/bash
set -e

# Swords 'n Magic and Stuff dedicated server (Windows only, UE 4.26, run
# headless under distro Wine). Steam app 2058450 (anonymous SteamCMD, Windows
# platform); the game is app 810040.
#   7777/udp  - game port (SNM_PORT, "-Port=")
#   27015/udp - Steam query port (SNM_QUERY_PORT, "-QueryPort="), A2S
# The server registers with the Steam master list and advertises both numbers
# as it sees them inside the container, so the platform publishes both ports
# with the same number inside and outside.
#
# Settings: the game reads SNM_NAME, SNM_PASSWORD, SNM_MAX_PLAYERS,
# SNM_OWNER_STEAM_ID, SNM_DAYS_UNTIL_RESET, SNM_RESET_TIME_OF_DAY and
# SNM_RESET_WARNINGS_IN_MINUTES from its environment; they win over Game.ini
# (checked). start.sh checks each value, exports the checked value under the
# same name (so the game never sees a raw one) and removes Game.ini, so a
# leftover file can never add a setting. Environment values are passed as they
# are (no file is written), so a value cannot change another setting.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=810040
unset DISPLAY

GAME_EXE=SNMASServer-Win64-Shipping.exe
GAME_DIR=/game/SNM2020/Binaries/Win64
GAME_BIN=$GAME_DIR/$GAME_EXE
SAVED=/game/SNM2020/Saved
SAVE_DIR="$SAVED/SaveGames"
CONFIG_DIR="$SAVED/Config/WindowsServer"
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/SNM2020.log"
WORDS_FILE="$LOG_DIR/Allowed-Words.txt"
STATE_DIR=/game/.bipops
DEFAULT_NAME_FILE="$STATE_DIR/swordsnmagic-default-name"

# The install has a 450 KB launcher (SNMASServer.exe) in the root next to the
# 83 MB shipping exe; a cut download leaves the big one short or missing.
if [ ! -f "$GAME_BIN" ] || [ "$(stat -c %s "$GAME_BIN")" -lt 50000000 ] \
  || [ ! -f /game/SNM2020/Content/Paks/SNM2020-WindowsServer.pak ]; then
  echo "ERROR: $GAME_BIN or the game pak is missing or incomplete; the install did not complete" >&2
  exit 1
fi

# --- settings ---------------------------------------------------------------

int_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]{1,6}$ ]] || [ "$((10#$value))" -lt "$min" ] || [ "$((10#$value))" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a whole number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$((10#$value))"
}

PORT="$(int_setting SNM_PORT 7777 1024 65535)"
QUERY_PORT="$(int_setting SNM_QUERY_PORT 27015 1024 65535)"
if [ "$PORT" = "$QUERY_PORT" ]; then
  echo "ERROR: SNM_PORT and SNM_QUERY_PORT are both $PORT; the game and the Steam query need their own ports" >&2
  exit 1
fi
# The vendor: "Kindred Games has only tested up to 16 players at this time.
# Anything more than that is currently unsupported." The server itself takes
# any number (300 was applied; A2S then reported 300 mod 256). The platform
# passes 0 for "the size's maximum".
[ "${SNM_MAX_PLAYERS:-}" = 0 ] && SNM_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting SNM_MAX_PLAYERS 16 1 16)"

# Owner: the game refuses to start without one ("Invalid DedSrv_OwnerSteamID;
# you must specify a valid Steam user's ID ... Stopping server."), but takes
# any non-empty text. The owner gets the admin panel (in the pause menu) and
# can add moderators. Only a SteamID64 (17 digits, 7656119...) is passed on;
# anything else becomes 0, which no Steam account has, so nobody is the owner.
OWNER="$(printf '%s' "${SNM_OWNER_STEAM_ID:-}" | tr -d ' \t\r\n')"
if [[ "$OWNER" =~ ^7656119[0-9]{10}$ ]]; then
  OWNER_NOTE="owner set"
else
  if [ -n "$OWNER" ]; then
    echo "WARNING: SNM_OWNER_STEAM_ID is not a 17-digit SteamID64 (7656119...); the server has no owner (nobody gets the admin panel)" >&2
  fi
  OWNER=0
  OWNER_NOTE="no owner"
fi

# Password: any text; control characters are dropped. The game publishes it
# in clear in its public Steam query rules (Password_s), so it only keeps
# strangers from joining by accident. The server also prints it at boot: the
# log is masked below.
PASSWORD="$(printf '%s' "${SNM_PASSWORD:-}" | tr -d '\000-\037\177' | cut -c1-64)"

# Reset: the server reloads its world every SNM_DAYS_UNTIL_RESET days at
# SNM_RESET_TIME_OF_DAY (HH:MM, the container's time zone, UTC), inside the
# running process (~18 s, no exit; an empty world's save was the same after
# it). The vendor "HIGHLY" recommends 1 day. See README (Reset).
DAYS_UNTIL_RESET="$(int_setting SNM_DAYS_UNTIL_RESET 1 1 365)"
RESET_TIME="$(printf '%s' "${SNM_RESET_TIME_OF_DAY:-}" | tr -d ' ')"
if [[ "$RESET_TIME" =~ ^([01]?[0-9]|2[0-3]):([0-5][0-9])$ ]]; then
  RESET_TIME="$(printf '%02d:%s' "$((10#${BASH_REMATCH[1]}))" "${BASH_REMATCH[2]}")"
else
  [ -n "$RESET_TIME" ] && echo "WARNING: SNM_RESET_TIME_OF_DAY='$RESET_TIME' is not a 24-hour time HH:MM; using 00:00" >&2
  RESET_TIME="00:00"
fi
# Warnings before a reset, in minutes: whole numbers 1-1440, sent to the game
# in descending order as the vendor requires.
WARNINGS="$(printf '%s' "${SNM_RESET_WARNINGS_IN_MINUTES:-60,30,5,1}" | tr ', ;' '\n\n\n' \
  | grep -E '^[0-9]{1,4}$' | awk '$1 >= 1 && $1 <= 1440 { print $1 + 0 }' | sort -rnu | head -10 | paste -sd, -)"
[ -z "$WARNINGS" ] && WARNINGS="60,30,5,1"

# Server name: 2 to 5 different words from the game's list of allowed words
# (case is fixed by the game). The game splits the name at spaces and checks
# each word, so the list's few two-word places ("Sleepy Haven") can never
# pass. Any other name makes the server log "Invalid server name ..." and
# exit, so start.sh checks the name first and falls back to this server's
# default name, with a warning. The server rewrites Allowed-Words.txt at
# every start; until it exists, the list below (build 22822160) is used.
BUILTIN_WORDS="Goblin Rat Crab Bandit Scarecrow Chicken Cow Skeleton Slime Pumpkin Shrubrian Fawn Dryad Human Drakkin Elf Boar Snail Wolf Stag Spider Orc Boss Pirate Fish Bug Horse Lockjaw Shade Sheep Druid Drune Farmer Bear Ghost Golem Cat Kitten Fox Dog Gatekeeper Grimwick Dragon Wyvern Necromancer Warrior Archer Thief Rogue Wizard Barbarian Alchemist Wasp Bee Griffin Turtle Azura Ramshackle Farmlands DewDrop Dockyard Tavern Grove Graveyard Chillthorn Mountain Museum Blackrook Bonereach Crypt Ruins Cellar Nowhere Townsquare Market Sword Dagger Axe Hammer Staff Bow Wand Arrow Tome Slingshot Treasure Key Spear Scythe Gauntlet Gem Diamond Bank Magic Swords Stuff Shard Honey Iron Copper Cobalt Astralite Lava Meteor Tree Pickaxe Plank Ship Mushroom Gold Stick Pancakes Potato Puzzle Of The And To Trade With Fashion Game Dedicated Server Village Hall Guild Cult World Run Chill Chat Hangout Club Farm Selling Help Buying Spoilers Jazz King Queen Party Group Brave 'n Cool For Above Mighty Day Night Looking"
allowed_words() { # one word per line, lower case
  if [ -s "$WORDS_FILE" ]; then
    tr -d '\r' <"$WORDS_FILE" | tail -n +2 | grep -v -e '^---' -e ' ' -e '^$'
  else
    printf '%s\n' $BUILTIN_WORDS
  fi | tr '[:upper:]' '[:lower:]'
}
# section <n>: the words of section n (1 creatures, 2 places, 3 things) of the
# current list, single words only.
section_words() {
  if [ -s "$WORDS_FILE" ]; then
    tr -d '\r' <"$WORDS_FILE" | awk -v n="$1" '/^---/ { s++; next } s == n && NF == 1 { print }'
  else
    case "$1" in
      1) printf '%s\n' Goblin Rat Crab Bandit Skeleton Slime Wolf Orc Pirate Dragon Wizard Golem ;;
      2) printf '%s\n' Tavern Grove Crypt Ruins Market Dockyard Graveyard Museum ;;
      3) printf '%s\n' Sword Dagger Axe Hammer Staff Bow Wand Tome Gem Honey Potato Pancakes ;;
    esac
  fi
}
# name_problem "<name>": empty if the game would take the name, else why not.
name_problem() {
  local words=() word seen="" allowed
  read -r -a words <<<"$1"
  [ "${#words[@]}" -lt 2 ] && { echo "it has fewer than 2 words"; return; }
  [ "${#words[@]}" -gt 5 ] && { echo "it has more than 5 words"; return; }
  allowed="$(allowed_words)"
  for word in "${words[@]}"; do
    word="${word,,}"
    grep -qxF -- "$word" <<<"$allowed" || { echo "the word '$word' is not on the game's list"; return; }
    grep -qxF -- "$word" <<<"$seen" && { echo "the word '$word' is used twice"; return; }
    seen+="$word"$'\n'
  done
}
# This server's default name: three random words (a creature, a thing, a
# place), picked at the first start and kept in /game, so two servers rarely
# share a name and one server keeps its name across restarts. (Two servers
# may share a name: both get a Steam session.)
pick_default_name() {
  local c t p
  c="$(section_words 1 | shuf -n1)"; t="$(section_words 3 | shuf -n1)"; p="$(section_words 2 | shuf -n1)"
  printf '%s %s %s' "${c:-Goblin}" "${t:-Sword}" "${p:-Tavern}"
}
default_name() {
  local name=""
  [ -s "$DEFAULT_NAME_FILE" ] && name="$(head -1 "$DEFAULT_NAME_FILE")"
  if [ -z "$name" ] || [ -n "$(name_problem "$name")" ]; then
    name="$(pick_default_name)"
    [ -n "$(name_problem "$name")" ] && name="Goblin Sword Tavern"
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$name" >"$DEFAULT_NAME_FILE"
  fi
  printf '%s' "$name"
}
choose_name() {
  local wanted problem
  wanted="$(printf '%s' "${SNM_NAME:-}" | tr -s '\000-\040\177' ' ' | sed 's/^ //; s/ $//')"
  if [ -z "$wanted" ]; then
    default_name
    return
  fi
  problem="$(name_problem "$wanted")"
  if [ -n "$problem" ]; then
    echo "WARNING: server name '$(printf '%s' "$wanted" | tr -dc "A-Za-z' " | cut -c1-80)' cannot be used: $problem. The name must be 2 to 5 different words from the game's list (Allowed-Words.txt); using this server's default name '$(default_name)'" >&2
    default_name
    return
  fi
  printf '%s' "$wanted"
}

export SNM_NAME SNM_PASSWORD SNM_MAX_PLAYERS SNM_OWNER_STEAM_ID SNM_DAYS_UNTIL_RESET SNM_RESET_TIME_OF_DAY SNM_RESET_WARNINGS_IN_MINUTES
SNM_NAME="$(choose_name)"
SNM_PASSWORD="$PASSWORD"
SNM_MAX_PLAYERS="$MAX_PLAYERS"
SNM_OWNER_STEAM_ID="$OWNER"
SNM_DAYS_UNTIL_RESET="$DAYS_UNTIL_RESET"
SNM_RESET_TIME_OF_DAY="$RESET_TIME"
SNM_RESET_WARNINGS_IN_MINUTES="$WARNINGS"
# An empty SNM_PASSWORD would still count as "set"; leave it out instead.
[ -z "$SNM_PASSWORD" ] && unset SNM_PASSWORD

mkdir -p "$SAVE_DIR" "$LOG_DIR" "$CONFIG_DIR" "$STATE_DIR"
# Game.ini would fill any setting left out above (a password from an old
# file, say): remove it, the environment carries every setting.
rm -f "$CONFIG_DIR/Game.ini"

# --- Wine -------------------------------------------------------------------

if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once; run it with the noterm
# shim so only start.sh decides when Wine ends (see Stop); cleanup kills it.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

# --- stop -------------------------------------------------------------------

# Stop: the server does not save on exit (a console Ctrl+C closes the log in
# ~1.5 s and writes nothing; SIGTERM ends Wine at once). The world is saved
# every ~60 s (Global_A.Data and Global_B.Data in turn, ~240 KB, also on an
# empty server), so a stop loses at most the last minute. The hook only keeps
# a stop out of a save in progress: it waits until the newest save file has
# not changed for a second (at most 3 s), then ends the server.
STOPPING=""
game_pid() { pgrep -u "$(id -u)" -f '^Z:.game.SNM2020.Binaries.Win64.SNMASServer-Win64-Shipping\.exe' | head -1; }
newest_save_age_ms() {
  local newest
  newest="$(find "$SAVE_DIR" -maxdepth 1 -name 'Global_*.Data' -printf '%T@\n' 2>/dev/null | sort -n | tail -1)"
  [ -z "$newest" ] && { echo 999999; return; }
  awk -v t="$newest" -v now="$(date +%s.%N)" 'BEGIN { printf "%d", (now - t) * 1000 }'
}
cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # does not save on exit, so kill Wine at once.
  pkill -KILL -u "$(id -u)" -f '\.exe( |$)|wineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
}
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  STOPPING=1
  local game age
  game="$(game_pid)"
  for _ in $(seq 1 12); do
    age="$(newest_save_age_ms)"
    [ "$age" -ge 1000 ] && break
    sleep 0.25
  done
  echo "Stopping Swords 'n Magic and Stuff (pid ${game:-none}): no save on exit, the world was last saved $((age / 1000)) s ago"
  cleanup
  sleep 0.5
  exit 0
}
trap stop_server TERM INT
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored (Wine unblocks HUP in some threads but installs no handler,
# so an inherited "ignore" holds).
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

prune_logs() {
  # UE renames the last log to SNM2020-backup-<time>.log and the game writes
  # one SnMDedSrv-<time>.log per start; keep five of each.
  ls -1t "$LOG_DIR"/SNM2020-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
  ls -1t "$LOG_DIR"/SnMDedSrv-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
  # Each start also leaves a Saved/Config/CrashReportClient/UE4CC-* folder; keep three.
  ls -1dt "$SAVED"/Config/CrashReportClient/UE4CC-* 2>/dev/null | tail -n +4 | while read -r old; do rm -rf "$old"; done
}

# run_server: launch once, follow its log, return the game's exit code.
run_server() {
  prune_logs
  touch "$LOG_DIR/.launch"
  local world_state="new world"
  ls "$SAVE_DIR"/Global_*.Data >/dev/null 2>&1 && world_state="saved world (SaveGames/Global_*.Data)"
  echo "Starting Swords 'n Magic and Stuff: name '$SNM_NAME', $world_state, port $PORT/udp, query port $QUERY_PORT/udp, max players $SNM_MAX_PLAYERS, $OWNER_NOTE, password $([ -n "${SNM_PASSWORD:-}" ] && echo set || echo none), reset every $SNM_DAYS_UNTIL_RESET day(s) at $SNM_RESET_TIME_OF_DAY UTC (warnings $SNM_RESET_WARNINGS_IN_MINUTES min)"

  # stdout only repeats Steam's assertion noise; the log file has the
  # server's own lines.
  cd "$GAME_DIR"
  term_blocked wine "$GAME_BIN" SNM2020 "-Port=$PORT" "-QueryPort=$QUERY_PORT" -log -FORCELOGFLUSH >/dev/null 2>&1 &
  SERVER_PID=$!
  cd /game

  # Log filter: CRs stripped, the password masked (the server prints
  # 'Password: "<value>"' in its session configuration at every start).
  (
    trap '' TERM INT HUP
    # Wait for this run's log file: the server moves the old one aside first.
    for _ in $(seq 1 240); do
      [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.5
    done
    exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
  ) | (
    trap '' TERM INT HUP
    exec sed -u -E -e 's/\r$//' -e 's/^(\s*Password: ).*/\1"***"/'
  ) | /gameservers/_shared/mask-secrets SNM_PASSWORD &
  local tail_pid=$!

  # A refused setting ("Invalid server name ...", "Invalid DedSrv_...") makes
  # the server log "Stopping dedicated server" and exit, but Steam's file
  # writer can keep the process alive for minutes; end it after 20 s.
  local rc
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    if grep -q "LogSnMDedicatedServer: Stopping dedicated server" "$LOG" 2>/dev/null && [ "$LOG" -nt "$LOG_DIR/.launch" ]; then
      for _ in $(seq 1 40); do kill -0 "$SERVER_PID" 2>/dev/null || break; sleep 0.5; done
      cleanup
      break
    fi
    sleep 2 &
    wait $! 2>/dev/null || true
  done
  set +e
  wait "$SERVER_PID"
  rc=$?
  wait "$tail_pid" 2>/dev/null
  set -e
  return "$rc"
}

relaunches=0
while :; do
  set +e
  run_server
  RC=$?
  set -e
  cleanup
  sleep 1
  [ -n "$STOPPING" ] && exit 0
  # The game's word list can change with an update: a name that passed the
  # old list is refused at boot. Fall back to the default name once.
  if grep -q "Invalid server name" "$LOG" 2>/dev/null && [ "$relaunches" -lt 1 ]; then
    relaunches=$((relaunches + 1))
    echo "WARNING: the game refused the server name '$SNM_NAME' (its word list changed); restarting with this server's default name" >&2
    rm -f "$DEFAULT_NAME_FILE"
    SNM_NAME="$(default_name)"
    LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p
    continue
  fi
  echo "Swords 'n Magic and Stuff exited with code $RC"
  exit "$RC"
done
