#!/bin/bash
set -e

# The Lord of the Rings: Return to Moria dedicated server (Windows only, UE4,
# run under distro Wine). Steam app 3349480 (anonymous SteamCMD, Windows
# platform); the game is app 2933130.
# https://www.returntomoria.com/news-updates/dedicated-server
#   7777/udp - game port (MORIA_PORT). The server advertises this port to
#              clients and in its invite code session, so publish it with the
#              same external and internal number.
#
# Settings live in MoriaServerConfig.ini, which the server reads at start and
# may rewrite. This script merges the managed keys into it before every start;
# the password goes into the file only (never the command line or the log).
#
# Joining: by invite code (printed at start: "Started hosting the game. Invite
# code: ...") or directly by address and port.
#
# The server reads its console with ReadConsoleInput, which a pipe or a pty
# cannot feed under Wine ("Failed to read console: 'Invalid handle.'"). With a
# display, Wine gives it a real console (conhost); /usr/lib/bipops/winecon.exe
# attaches to it to type commands (exit, players, setdifficulty) and to copy
# its output to this script's stdout. The server gets a private Xvfb for that.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all

GAME_EXE=MoriaServer-Win64-Shipping.exe
GAME_BIN="/game/Moria/Binaries/Win64/$GAME_EXE"
SAVED=/game/Moria/Saved
# The server keeps its config, permissions and rules files next to
# MoriaServer.exe. They live in $SAVED/Server (inside the backupdir) and are
# symlinked into /game; see adopt_root_files.
SERVER_FILES="$SAVED/Server"
SAVES="$SAVED/SaveGamesDedicated"
CONFIG="$SERVER_FILES/MoriaServerConfig.ini"
LOG_FILE="$SAVED/Logs/Moria.log"
WINECON=/usr/lib/bipops/winecon.exe

if [ ! -f "$GAME_BIN" ]; then
  echo "ERROR: $GAME_BIN is missing; the install did not complete" >&2
  exit 1
fi

int_setting() {
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$value"
}

choice_setting() {
  local name="$1" default="$2"
  shift 2
  local value="${!name:-$default}"
  value="${value,,}"
  local ok
  for ok in "$@"; do
    if [ "$value" = "$ok" ]; then
      echo "$value"
      return
    fi
  done
  echo "WARNING: $name='${!name}' is not one of: $*; using $default" >&2
  echo "$default"
}

LEVELS=(verylow low default high veryhigh)
MORIA_PORT="$(int_setting MORIA_PORT 7777 1 65535)"
MORIA_WORLD_TYPE="$(choice_setting MORIA_WORLD_TYPE campaign campaign sandbox)"
MORIA_DIFFICULTY="$(choice_setting MORIA_DIFFICULTY normal story solo normal hard custom)"
# Custom difficulty (only used with MORIA_DIFFICULTY=custom). Defaults are the
# server's own (its stock config has EnemyAggression=high).
CUSTOM_KEYS=(CombatDifficulty EnemyAggression SurvivalDifficulty MiningDrops WorldDrops HordeFrequency SiegeFrequency PatrolFrequency)
declare -A CUSTOM_ENV=(
  [CombatDifficulty]=MORIA_COMBAT_DIFFICULTY [EnemyAggression]=MORIA_ENEMY_AGGRESSION
  [SurvivalDifficulty]=MORIA_SURVIVAL_DIFFICULTY [MiningDrops]=MORIA_MINING_DROPS
  [WorldDrops]=MORIA_WORLD_DROPS [HordeFrequency]=MORIA_HORDE_FREQUENCY
  [SiegeFrequency]=MORIA_SIEGE_FREQUENCY [PatrolFrequency]=MORIA_PATROL_FREQUENCY
)
# Not every key takes every level (1.6.7 console, "setcustomdifficulty"):
# EnemyAggression has no verylow, and Survival, Mining and World drops have no
# veryhigh (the server silently uses the next level).
declare -A CUSTOM
for key in "${CUSTOM_KEYS[@]}"; do
  default=default
  levels=("${LEVELS[@]}")
  case "$key" in
    EnemyAggression) default=high levels=(low default high veryhigh) ;;
    SurvivalDifficulty | MiningDrops | WorldDrops) levels=(verylow low default high) ;;
  esac
  CUSTOM[$key]="$(choice_setting "${CUSTOM_ENV[$key]}" "$default" "${levels[@]}")"
done

# Seed: "random" or a positive number of up to ten digits (the server's rule).
MORIA_SEED="${MORIA_SEED:-random}"
if [ "${MORIA_SEED,,}" = random ]; then
  MORIA_SEED=random
elif ! [[ "$MORIA_SEED" =~ ^[0-9]{1,10}$ ]] || [ "$MORIA_SEED" -gt 2147483647 ]; then
  echo "WARNING: MORIA_SEED='$MORIA_SEED' is not 'random' or a number up to 2147483647; using random" >&2
  MORIA_SEED=random
fi

# World name: one line, no double quotes (the value is written quoted).
MORIA_WORLD_NAME="${MORIA_WORLD_NAME:-BipOps Moria World}"
MORIA_WORLD_NAME="$(printf '%s' "$MORIA_WORLD_NAME" | tr -d '"\r\n' | cut -c1-64)"
[ -z "${MORIA_WORLD_NAME// /}" ] && MORIA_WORLD_NAME="BipOps Moria World"

# A specific save file (name without .sav, as in SaveGamesDedicated). The server
# shuts down if it does not exist, so check first.
MORIA_WORLD_FILENAME="${MORIA_WORLD_FILENAME:-}"
MORIA_WORLD_FILENAME="${MORIA_WORLD_FILENAME%.sav}"
if [ -n "$MORIA_WORLD_FILENAME" ]; then
  if ! [[ "$MORIA_WORLD_FILENAME" =~ ^[A-Za-z0-9_.-]+$ ]] || [ ! -f "$SAVES/$MORIA_WORLD_FILENAME.sav" ]; then
    echo "WARNING: MORIA_WORLD_FILENAME='$MORIA_WORLD_FILENAME' is not a save in $SAVES ($(cd "$SAVES" 2>/dev/null && ls *.sav 2>/dev/null | sed 's/\.sav$//' | tr '\n' ' ')); loading the world by name instead" >&2
    MORIA_WORLD_FILENAME=""
  fi
fi

# The password must not hold characters that break the INI line.
MORIA_PASSWORD="${MORIA_PASSWORD:-}"
if [[ "$MORIA_PASSWORD" == *[$'\r\n']* ]]; then
  echo "WARNING: MORIA_PASSWORD has a line break; the server runs without a password" >&2
  MORIA_PASSWORD=""
fi

mkdir -p "$SERVER_FILES" "$SAVES" "$SAVED/Logs"

# adopt_root_files keeps the newest copy of each root file in $SERVER_FILES
# with a symlink in /game. The server replaces a file when it rewrites it
# (temp file + rename), which turns the symlink into a plain file: move that
# file into $SERVER_FILES and link it again. Runs at start, every minute
# and after the stop, so the backup has changes such as in-game blocks.
ROOT_FILES=(MoriaServerConfig.ini MoriaServerPermissions.txt MoriaServerRules.txt)
adopt_root_files() {
  local f
  for f in "${ROOT_FILES[@]}"; do
    if [ -f "/game/$f" ] && [ ! -L "/game/$f" ]; then
      mv -f "/game/$f" "$SERVER_FILES/$f"
    fi
    if [ -f "$SERVER_FILES/$f" ] && [ "$(readlink "/game/$f" 2>/dev/null)" != "$SERVER_FILES/$f" ]; then
      ln -sfn "$SERVER_FILES/$f" "/game/$f"
    fi
  done
}
adopt_root_files

# First start: the stock config the server writes (captured from 1.6.7), so
# the managed keys below are in place before the first world is created.
[ -f "$CONFIG" ] || tr -d '\r' </gameservers/returntomoria/MoriaServerConfig.default.ini | sed 's/$/\r/' >"$CONFIG"
[ -L /game/MoriaServerConfig.ini ] || ln -sfn "$CONFIG" /game/MoriaServerConfig.ini

# Message for joining players (MoriaServerRules.txt; "\n" starts a new line).
# The file is managed: a blank setting leaves it empty. The server reads it at
# start ("Loaded the rules file ..." / "No server rules found ...").
RULES_FILE="$SERVER_FILES/MoriaServerRules.txt"
perl -e 'my $t = substr($ENV{MORIA_RULES} // "", 0, 2000); $t =~ s/\\n/\n/g;
  print map { "$_\r\n" } split /\r?\n/, $t' >"$RULES_FILE.new"
mv -f "$RULES_FILE.new" "$RULES_FILE"
ln -sfn "$RULES_FILE" /game/MoriaServerRules.txt

# Merge the managed keys into the config (CRLF kept). Values come in through
# the environment, so the password never appears in a command line.
set_ini() {
  local section="$1" key="$2"
  INI_SECTION="$section" INI_KEY="$key" INI_VALUE="$3" perl -i -ne '
    BEGIN { $s = $ENV{INI_SECTION}; $k = $ENV{INI_KEY}; $v = $ENV{INI_VALUE}; }
    s/\r?\n\z//;
    if (/^\[(.*)\]\s*$/) {
      if ($in && !$done) { print "$k=$v\r\n"; $done = 1; }
      $in = ($1 eq $s);
    } elsif ($in && /^\Q$k\E\s*=/) {
      $_ = "$k=$v"; $done = 1;
    }
    print "$_\r\n";
    END { if (!$done) { print "[$s]\r\n" unless $in; print "$k=$v\r\n"; } }
  ' "$CONFIG"
}
set_ini Main OptionalPassword "$MORIA_PASSWORD"
set_ini World Name "\"$MORIA_WORLD_NAME\""
set_ini World OptionalWorldFilename "$MORIA_WORLD_FILENAME"
set_ini World.Create Type "$MORIA_WORLD_TYPE"
set_ini World.Create Seed "$MORIA_SEED"
set_ini World.Create Difficulty.Preset "$MORIA_DIFFICULTY"
for key in "${CUSTOM_KEYS[@]}"; do
  set_ini World.Create "Difficulty.Custom.$key" "${CUSTOM[$key]}"
done
set_ini Host ListenAddress ""
set_ini Host ListenPort "$MORIA_PORT"
set_ini Host AdvertiseAddress auto
set_ini Host AdvertisePort ""
set_ini Console Enabled true

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm
# shim (TERM, HUP, INT and QUIT ignored) so the game can still save on stop;
# cleanup ends it with "wineserver -k".
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

# The server renames Moria.log to Moria-backup-<time>.log at every start; keep
# the last five.
ls -1t "$SAVED"/Logs/Moria-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
[ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$SAVED/Logs/Moria-backup-bipops-$(date +%Y.%m.%d-%H.%M.%S).log"
: >"$LOG_FILE"
# Marks this launch (Status.json from an earlier run can still say running).
touch "$LOG_FILE.start"

difficulty_text="$MORIA_DIFFICULTY"
if [ "$MORIA_DIFFICULTY" = custom ]; then
  difficulty_text="custom ($(for key in "${CUSTOM_KEYS[@]}"; do printf '%s=%s ' "$key" "${CUSTOM[$key]}"; done | sed 's/ $//'))"
fi
echo "Starting Return to Moria: world '$MORIA_WORLD_NAME'${MORIA_WORLD_FILENAME:+ (save $MORIA_WORLD_FILENAME)}, port $MORIA_PORT/udp, password $([ -n "$MORIA_PASSWORD" ] && echo set || echo none), difficulty $difficulty_text; a new world is $MORIA_WORLD_TYPE with seed $MORIA_SEED"

con() { wine "$WINECON" "$@" 2>/dev/null; }

# Stop: the console command "exit" saves the world and quits ("Saves the
# current game and stop the server."): the save is written within a second and
# the log closes about 3 seconds later. SIGTERM and SIGHUP would kill it
# without a save, and Ctrl+C (SIGINT) exits after a minute without saving. s6
# and bip-stop-game send them to every process, so the server starts with TERM
# blocked and HUP ignored (term_blocked below), and this script's trap types
# "exit" instead. The bipops-ui HCL raises S6_KILL_GRACETIME to cover it.
SERVER_PID=""
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  echo "Stopping Return to Moria: saving the world..."
  wine "$WINECON" send "$GAME_EXE" exit 2>&1 | grep -v '^$' || true
  for _ in $(seq 1 40); do
    grep -q "Log file closed" "$LOG_FILE" 2>/dev/null && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.25
  done
  adopt_root_files
  cleanup
  sleep 1
  exit 0
}

# The wineserver (noterm), Wine's helpers (conhost, the dbus session Wine
# autolaunches) and the game ignore or block TERM; once the log is closed the
# game only waits, so end everything now instead of waiting for s6's KILL.
cleanup() {
  wineserver -k 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
}
trap stop_server TERM INT
# The container stop sends HUP right after TERM and takes down the log reader
# (SIGPIPE on the next echo); ignore both so stop_server can finish.
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored (Wine unblocks HUP in some threads but installs no handler,
# so an inherited "ignore" holds).
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# Private X display that outlives a TERM: Wine needs a display to give the
# server a console it can read (with none, the console thread fails and stops
# the server); s6 stops the container's svc-x11 before the save.
export DISPLAY=:96
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X96-lock
term_blocked Xvfb :96 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X96 ] && break
  sleep 0.2
done

# The server writes its log to Moria.log as it goes; its stdout through Wine
# is the same text, block-buffered, so it is dropped.
term_blocked wine "$GAME_BIN" Moria -log >/dev/null 2>&1 &
SERVER_PID=$!

# Game log, then the console lines that are not in it (world selection,
# "Started hosting the game. Invite code: ...", command replies). The filter
# ignores TERM and HUP so it still drains the last lines after a stop. Repeated
# "players" polls print only when the count line changes.
(
  trap '' TERM INT HUP
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null
) &
(
  trap '' TERM INT HUP
  for _ in $(seq 1 120); do
    con dump "$GAME_EXE" >/dev/null && break
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 1
  done
  # mawk block-buffers unless -W interactive; tr would too, so awk drops the CR.
  con tail "$GAME_EXE" | awk -W interactive '
    { sub(/\r$/, "") }
    /^$/ || /^> players$/ { next }
    /^Players: [0-9]+\/[0-9]+$/ { if ($0 == last) next; last = $0 }
    { print; fflush() }'
) &

# After the server is hosting (it writes "Status": "running" to Status.json,
# with the "Started hosting the game" console line): apply the difficulty to
# the loaded world (the config's difficulty only counts when a world is
# created) and poll the player list every minute.
STATUS_FILE="$SAVED/Config/Status.json"
(
  trap '' HUP
  while ! { [ "$STATUS_FILE" -nt "$LOG_FILE.start" ] && grep -q '"Status": "running"' "$STATUS_FILE"; }; do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 2
  done
  # The world's own difficulty first (what the save holds), then ours.
  con send "$GAME_EXE" difficulty
  sleep 1
  if [ "$MORIA_DIFFICULTY" = custom ]; then
    for key in "${CUSTOM_KEYS[@]}"; do
      con send "$GAME_EXE" setcustomdifficulty "$key" "${CUSTOM[$key]}"
      sleep 0.5
    done
  else
    con send "$GAME_EXE" setdifficulty "$MORIA_DIFFICULTY"
  fi
  sleep 1
  con send "$GAME_EXE" difficulty
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    con send "$GAME_EXE" players
    sleep 60
    adopt_root_files
  done
) &
HELPER_PID=$!

set +e
wait "$SERVER_PID"
RC=$?
set -e
kill "$HELPER_PID" 2>/dev/null || true
adopt_root_files
cleanup
sleep 1
echo "Return to Moria exited with code $RC"
exit "$RC"
