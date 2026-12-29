#!/bin/bash
set -e

# Cubic Odyssey dedicated server (Windows only, run under distro Wine,
# headless). Steam app 3858450 (anonymous SteamCMD, free, Windows platform);
# the game is app 3400000.
#   27001/udp - CUBICODYSSEY_PORT. Players join through Epic Online Services
#               (EOS): the server logs in to EOS, creates a lobby and prints its
#               connection key ("Lobby Key: DS-XXXXXX"). Game traffic is EOS
#               peer-to-peer (ICE): the server binds the UDP port only when a
#               player connects, with relays as the fallback. The platform
#               publishes the port with the same number inside and outside.
#
# Tested 2026-12-29 on build 27574003 ("v1.4.2.2.DEV", JUST-66). A start takes
# about 5 s from launch to the lobby key on a warm install; the first start
# also creates the Wine prefix (~20 s).

ulimit -c 0
cd /game/server

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=3400000

GAME_EXE=CubicOdysseyServer.exe
CONFIG=/game/config/server_config.txt
SAVE_DIR=/game/save_server
CONSOLE=/tmp/cubicodyssey-console

if [ ! -f "/game/server/$GAME_EXE" ] || [ ! -f /game/config/server_config.txt.sample ]; then
  echo "ERROR: /game/server/$GAME_EXE or the stock config is missing; the install did not complete" >&2
  exit 1
fi

int_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a whole number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$value"
}
is_true() { case "${1,,}" in true|1|yes|on) return 0 ;; *) return 1 ;; esac; }
# Values go inside "..." in the config file: no quotes, backslashes or line
# breaks.
config_text() { printf '%s' "$1" | tr -d '\r\n"\\'; }

PORT="$(int_setting CUBICODYSSEY_PORT 27001 1024 65535)"
# The server manual's default and largest slot count is 48.
MAX_PLAYERS="$(int_setting CUBICODYSSEY_MAX_PLAYERS 48 1 48)"
# 0 lets the server pick a random galaxy. The seed only shapes a NEW world:
# an existing save keeps its galaxy.
SEED="${CUBICODYSSEY_GALAXY_SEED:-0}"
if ! [[ "$SEED" =~ ^[0-9]{1,18}$ ]]; then
  echo "WARNING: CUBICODYSSEY_GALAXY_SEED='$SEED' is not a whole number (up to 18 digits); using 0 (random)" >&2
  SEED=0
fi
case "${CUBICODYSSEY_GAME_MODE:-adventure}" in
  adventure|creative) GAME_MODE="${CUBICODYSSEY_GAME_MODE:-adventure}" ;;
  *)
    echo "WARNING: CUBICODYSSEY_GAME_MODE='${CUBICODYSSEY_GAME_MODE}' is not adventure or creative; using adventure" >&2
    GAME_MODE=adventure
    ;;
esac
SERVER_NAME="$(config_text "${CUBICODYSSEY_SERVER_NAME:-BipOps Cubic Odyssey}" | cut -c1-63)"
[ -z "${SERVER_NAME// /}" ] && SERVER_NAME="BipOps Cubic Odyssey"
SERVER_PASSWORD="$(config_text "${CUBICODYSSEY_SERVER_PASSWORD:-}")"
# Masked in the output below if the server ever echoes it (it has not been
# seen to); it is never on the command line.
export CUBICODYSSEY_SERVER_PASSWORD="$SERVER_PASSWORD"

# Relaying through EOS stays on: the server sits behind the host's NAT, and a
# player whose own NAT defeats the direct (hole-punched) path still gets in
# through Epic's relays instead of failing to connect.
# The config file is written at every start and read by the server at every
# start (checked one key at a time; no reinstall needed). The server does not
# rewrite it.
tmp="$(mktemp /game/config/.server_config.XXXXXX)"
cat > "$tmp" <<EOF
GameParams
{
	m_server ServerParams
	{
		startingPort $PORT
		endingPort $PORT
		serverName "$SERVER_NAME"
		serverPassword "$SERVER_PASSWORD"
		maxPlayers $MAX_PLAYERS
		galaxySeed $SEED
		allowRelaying TRUE
		privateServer FALSE
		enableCrashDumps FALSE
		enableLogging FALSE
	}

	m_difficulty DifficultySettings
	{
		damagePlayerScale 1
		damagePirateScale 1
		damageCreatureScale 1
		damageDarknessScale 1
		damagePlayerShipScale 1
		damagePirateShipScale 1
		craftingCostScale 1
		tradingCostScale 1
		damageGearOnDeath true
		loseQbitsOnDeath true
	}
}
EOF
chmod 600 "$tmp"
mv -f "$tmp" "$CONFIG"

# The server writes the galaxy state to save_server/0/0/ but does not create
# that folder: without it every save fails ("Save NOT promoted (temp write
# failed): 0\0\93_sv_state.tmp") and only the meta/stats files persist.
mkdir -p "$SAVE_DIR/0/0"

# Keep the last five of the server's own log files (one per start, even with
# enableLogging FALSE).
ls -1t /game/server/logs/client_log_*.txt 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

# wineserver catches SIGTERM and shuts down at once, taking the game with it,
# and a container stop sends TERM to every process. Run it with the noterm
# shim so the game can still save on stop; cleanup kills it afterwards.
wineserver -k 2>/dev/null || true
LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p

if [ -s "$SAVE_DIR/0/0/93_sv_state.sav" ]; then
  world_state="existing world"
else
  world_state="new world (seed $SEED)"
fi
echo "Starting Cubic Odyssey: $world_state mode=$GAME_MODE port=$PORT/udp max_players=$MAX_PLAYERS password=$([ -n "$SERVER_PASSWORD" ] && echo set || echo none)"

# Stop: the console command "quit" saves the world (files written within
# 0.5 s), leaves the EOS lobby and logs "[EOS SDK] Shutdown Complete" within
# about a second, but the Wine process then lingers 8+ s. SIGTERM kills the
# server without a save, and s6 and bip-stop-game send it to every process,
# so the server starts with TERM and HUP ignored and this script's trap types
# "quit", waits for that line (the output filter touches $SHUTDOWN_MARK) and
# ends what is left.
SERVER_PID=""
SHUTDOWN_MARK=/tmp/cubicodyssey-shutdown
rm -f "$SHUTDOWN_MARK"
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game=$(pgrep -f "^Z:.game.server.$GAME_EXE" || true)
  echo "Stopping Cubic Odyssey: sending quit to the console (pid ${game:-none})"
  printf 'quit\r\n' >&3
  # Bounded to fit S6_KILL_GRACETIME (10 s): wait up to 8 s.
  for _ in $(seq 1 32); do
    [ -e "$SHUTDOWN_MARK" ] && break
    [ -n "$game" ] && kill -0 $game 2>/dev/null || break
    sleep 0.25
  done
  if [ -e "$SHUTDOWN_MARK" ]; then
    echo "Cubic Odyssey saved and shut down EOS; ending the server process"
  elif [ -n "$game" ] && kill -0 $game 2>/dev/null; then
    echo "Cubic Odyssey did not finish within 8 s of quit; killing it"
  fi
  cleanup
  sleep 1
  exit 0
}
cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # has exited (or crashed) by now, so kill what is left of Wine at once.
  pkill -KILL -u "$(id -u)" -f '\.exe( |$)|wineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -f '^/usr/bin/python3 /gameservers/cubicodyssey/pty-run.py' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
}
trap stop_server TERM INT
trap '' HUP PIPE

# Console: the server reads commands from its console ("help", "save",
# "quit", "list players", "key"). Its output is block-buffered on a pipe (the
# log showed nothing for minutes), so it runs on a pty (pty-run.py), which
# Wine treats as a terminal: lines arrive at once, wrapped in cursor escapes
# that the filter strips with the "# " prompt lines (the pty is 400 columns
# wide so long lines are not wrapped). Input comes from a FIFO that this
# script keeps open. pty-run.py and the server ignore TERM and HUP (an
# inherited SIG_IGN, which Wine keeps: /proc/<pid>/status SigIgn of the
# server has both bits); see pty-run.py for why util-linux "script" cannot be
# used.
rm -f "$CONSOLE"
mkfifo -m 600 "$CONSOLE"
exec 3<>"$CONSOLE"

/gameservers/cubicodyssey/pty-run.py 400 wine "$GAME_EXE" "-Port=$PORT" "-MaxPort=$PORT" "-MaxNumPlayers=$MAX_PLAYERS" "-Gamemode=$GAME_MODE" <&3 \
  > >(trap '' TERM INT HUP
      exec /gameservers/_shared/mask-secrets CUBICODYSSEY_SERVER_PASSWORD |
        sed -u -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\r//g' -e '/^#\? *$/d' -e 's/^# //' |
        awk -W interactive -v mark="$SHUTDOWN_MARK" '{ print; fflush() } /\[EOS SDK\] Shutdown Complete/ { printf "" > mark; close(mark) }') 2>&1 &
SERVER_PID=$!

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Cubic Odyssey exited with code $RC"
exit "$RC"
