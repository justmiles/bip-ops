#!/bin/bash
set -e

# Alchemy Factory dedicated server (Windows only, UE 5.7, experimental, run
# under distro Wine). Steam app 4550060 (anonymous SteamCMD, Windows
# platform); the game is app 3669570.
#   9877/udp - game port (ALCHEMY_PORT, server_port)
#   9878/udp - Steam query port (ALCHEMY_QUERY_PORT, query_port): A2S and the
#              Steam server list, which the in-game browser reads.
# With server_relay=0 (always, see below) the server advertises its public
# address with these port numbers as they are inside the container, so the
# outside ports must match.
#
# Settings: ServerConfig.ini, [ServerSettings], rewritten from the
# environment at every start (the server only creates it when it is missing,
# and a Steam validate would not restore it, but an old file must never win).
# It is kept outside the install (-ServerConfig=) and readable only by this
# user: it holds the passwords.

ulimit -c 0
cd /game

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
# Wine's GStreamer media backend can crash UE servers in the container
# (PixARK); the server plays no media, so it is off with .NET and the HTML engine.
export WINEDLLOVERRIDES="winegstreamer=d;mscoree=d;mshtml=d"
export SteamAppId=3669570

GAME_EXE=AlchemyFactoryServer-Win64-Shipping.exe
GAME_BIN=/game/AlchemyFactory/Binaries/Win64/$GAME_EXE
SAVED=/game/AlchemyFactory/Saved
SAVE_DIR="$SAVED/SaveGames"
LOG_DIR="$SAVED/Logs"
LOG="$LOG_DIR/AlchemyFactory.log"
CONFIG_DIR=/game/.bipops
CONFIG="$CONFIG_DIR/ServerConfig.ini"
CONFIG_WIN='Z:\game\.bipops\ServerConfig.ini'

if [ ! -f "$GAME_BIN" ]; then
  echo "ERROR: $GAME_BIN is missing; the install did not complete" >&2
  exit 1
fi

# --- settings ---------------------------------------------------------------

int_setting() { # name default min max
  local name="$1" default="$2" min="$3" max="$4"
  local value="${!name:-$default}"
  if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -lt "$min" ] || [ "$value" -gt "$max" ]; then
    [ -n "${!name:-}" ] && echo "WARNING: $name='$value' is not a whole number from $min to $max; using $default" >&2
    value="$default"
  fi
  echo "$((10#$value))"
}

bool_setting() { # name default -> 1|0
  case "$(printf '%s' "${!1:-$2}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|on) echo 1 ;;
    0|false|no|off) echo 0 ;;
    *) echo "WARNING: $1='${!1}' is not true or false; using $2" >&2; bool_setting_default "$2" ;;
  esac
}
bool_setting_default() { case "$1" in 1|true) echo 1 ;; *) echo 0 ;; esac; }

# One INI value on one line: control characters (a newline would start a new
# key) are dropped, and so are the characters the server's INI reader treats
# specially (quotes and backslashes; see README). Leading and trailing spaces
# are trimmed, since the reader trims them too.
ini_text() {
  printf '%s' "$1" | tr -d '\000-\037\177"\\' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

PORT="$(int_setting ALCHEMY_PORT 9877 1024 65535)"
QUERY_PORT="$(int_setting ALCHEMY_QUERY_PORT 9878 1024 65535)"
if [ "$QUERY_PORT" = "$PORT" ]; then
  echo "ERROR: ALCHEMY_PORT and ALCHEMY_QUERY_PORT are both $PORT; they must differ" >&2
  exit 1
fi
# The platform passes 0 for "the size's maximum".
[ "${ALCHEMY_MAX_PLAYERS:-}" = 0 ] && ALCHEMY_MAX_PLAYERS=""
MAX_PLAYERS="$(int_setting ALCHEMY_MAX_PLAYERS 8 1 8)"
# autosave_mode 1 saves every 5 minutes, 2 every 10 minutes (measured from
# the server start); either mode also saves at each new in-game day. Mode 0
# (only when the players sleep) and 3 (never) are not offered: a stop does
# not save, so the timer bounds what a stop can lose.
case "${ALCHEMY_AUTOSAVE_MINUTES:-5}" in
  5) AUTOSAVE=1 ;;
  10) AUTOSAVE=2 ;;
  *) echo "WARNING: ALCHEMY_AUTOSAVE_MINUTES='${ALCHEMY_AUTOSAVE_MINUTES}' is not 5 or 10; using 5" >&2; AUTOSAVE=1 ;;
esac
PUBLIC="$(bool_setting ALCHEMY_PUBLIC true)"
PAUSE_EMPTY="$(bool_setting ALCHEMY_PAUSE_WHEN_EMPTY true)"

DEFAULT_NAME="BipOps Alchemy Factory"
SERVER_NAME="$(ini_text "${ALCHEMY_SERVER_NAME:-$DEFAULT_NAME}" | cut -c1-31 | sed -e 's/[[:space:]]*$//')"
[ -z "$SERVER_NAME" ] && SERVER_NAME="$DEFAULT_NAME"

PASSWORD="$(ini_text "${ALCHEMY_PASSWORD:-}")"
if [ "$PASSWORD" != "${ALCHEMY_PASSWORD:-}" ]; then
  echo "ERROR: ALCHEMY_PASSWORD may not contain quotes, backslashes, control characters or leading/trailing spaces; the server was not started so it does not run with a different password" >&2
  exit 1
fi
# No admin password set: a random one per start, never printed, so nobody can
# become admin (an empty admin_password must not be guessable as "").
ADMIN_PASSWORD="$(ini_text "${ALCHEMY_ADMIN_PASSWORD:-}")"
if [ "$ADMIN_PASSWORD" != "${ALCHEMY_ADMIN_PASSWORD:-}" ]; then
  echo "ERROR: ALCHEMY_ADMIN_PASSWORD may not contain quotes, backslashes, control characters or leading/trailing spaces" >&2
  exit 1
fi
ADMIN_STATE=set
if [ -z "$ADMIN_PASSWORD" ]; then
  ADMIN_PASSWORD="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32)"
  ADMIN_STATE="none (random, nobody can become admin)"
fi
export ALCHEMY_PASSWORD="$PASSWORD" ALCHEMY_ADMIN_SECRET="$ADMIN_PASSWORD"

mkdir -p "$CONFIG_DIR" "$SAVE_DIR" "$LOG_DIR"
chmod 700 "$CONFIG_DIR"
tmp="$(mktemp "$CONFIG_DIR/.cfg.XXXXXX")"
chmod 600 "$tmp"
# server_relay=0: players join by address (and by join code or the server
# list); the platform gives every server a public address.
printf '[ServerSettings]\r\nserver_name=%s\r\nserver_public=%s\r\nserver_port=%s\r\nquery_port=%s\r\nserver_relay=0\r\nserver_lan=0\r\nserver_password=%s\r\nadmin_password=%s\r\nmax_clients=%s\r\nmax_admins=4\r\nautosave_mode=%s\r\npause_when_empty=%s\r\nsession_retry_seconds=15\r\n' \
  "$SERVER_NAME" "$PUBLIC" "$PORT" "$QUERY_PORT" "$PASSWORD" "$ADMIN_PASSWORD" "$MAX_PLAYERS" "$AUTOSAVE" "$PAUSE_EMPTY" >"$tmp"
mv -f "$tmp" "$CONFIG"

# --- Wine -------------------------------------------------------------------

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

# UE renames the last log to AlchemyFactory-backup-<time>.log at each start;
# keep five.
ls -1t "$LOG_DIR"/AlchemyFactory-backup-*.log 2>/dev/null | tail -n +6 | while read -r old; do rm -f "$old"; done
# Each start also leaves a Saved/Config/CrashReportClient/UECC-* folder; keep three.
ls -1dt "$SAVED"/Config/CrashReportClient/UECC-* 2>/dev/null | tail -n +4 | while read -r old; do rm -rf "$old"; done
touch "$LOG_DIR/.launch"

save_state="new world"
latest="$(find "$SAVE_DIR" -name '*.sav' -printf '%T@ %P\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2- || true)"
[ -n "$latest" ] && save_state="saved world $latest"
echo "Starting Alchemy Factory: name '$SERVER_NAME', $save_state, port $PORT/udp, query port $QUERY_PORT/udp, max players $MAX_PLAYERS, public $PUBLIC, autosave every $([ "$AUTOSAVE" = 2 ] && echo 10 || echo 5) min, pause when empty $PAUSE_EMPTY, password $([ -n "$PASSWORD" ] && echo set || echo none), admin password $ADMIN_STATE"

# --- stop -------------------------------------------------------------------

game_pid() { pgrep -u "$(id -u)" -f '^Z:.game.AlchemyFactory.Binaries.Win64.AlchemyFactoryServer-Win64-Shipping\.exe' | head -1; }
stop_server() {
  # No set -e here: the stop also TERMs our own "sleep", which must not abort.
  set +e
  local game
  game="$(game_pid)"
  echo "Stopping Alchemy Factory: sending Ctrl+C to the server (pid ${game:-none})"
  [ -n "$game" ] && kill -INT "$game" 2>/dev/null
  # Bounded to fit S6_KILL_GRACETIME (10 s): wait up to 8 s.
  for _ in $(seq 1 32); do
    grep -q 'Log file closed' "$LOG" 2>/dev/null && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
    [ -n "$game" ] && kill -0 "$game" 2>/dev/null || break
    sleep 0.25
  done
  sleep 0.5
  cleanup
  exit 0
}
cleanup() {
  # "wineserver -k" can wait about 15 s for Wine's helper services; the game
  # has exited (or crashed) by now, so kill what is left of Wine at once.
  pkill -KILL -u "$(id -u)" -f '\.exe( |$)|wineserver' 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-daemon 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x dbus-launch 2>/dev/null || true
  pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
}
trap stop_server TERM INT
trap '' HUP PIPE

# Start a command with TERM blocked (perl sigprocmask, which survives exec)
# and HUP ignored (Wine unblocks HUP in some threads but installs no handler,
# so an inherited "ignore" holds).
term_blocked() {
  perl -MPOSIX -e '$SIG{HUP} = "IGNORE"; sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGHUP)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' "$@"
}

# Private display, only so that Wine gives the server a console (a console
# Ctrl+C on stop; headless the same SIGINT kills it on the spot).
export DISPLAY=:95
pkill -KILL -u "$(id -u)" -x Xvfb 2>/dev/null || true
rm -f /tmp/.X95-lock
term_blocked Xvfb :95 -screen 0 640x480x16 -nolisten tcp >/dev/null 2>&1 &
for _ in $(seq 1 50); do
  [ -e /tmp/.X11-unix/X95 ] && break
  sleep 0.2
done

# stdout carries only Display-level lines; the log file has everything.
cd /game/AlchemyFactory/Binaries/Win64
term_blocked wine "$GAME_BIN" -log "-ServerConfig=$CONFIG_WIN" "-Port=$PORT" "-QueryPort=$QUERY_PORT" >/dev/null 2>&1 &
SERVER_PID=$!
cd /game

# Log filter: CRs stripped, passwords masked (mask-secrets for the values,
# sed for the join URL options a client sends: "?RoomPwd=" / "Password="),
# and the join code line repeated every minute is shown once per change.
(
  trap '' TERM INT HUP
  for _ in $(seq 1 240); do
    [ -f "$LOG" ] && [ "$LOG" -nt "$LOG_DIR/.launch" ] && break
    kill -0 "$SERVER_PID" 2>/dev/null || break
    sleep 0.5
  done
  exec tail -n +1 -F --pid="$SERVER_PID" "$LOG" 2>/dev/null
) | (
  trap '' TERM INT HUP
  exec sed -u -E -e 's/\r$//' -e 's/((RoomPwd|Password|AdminPwd)=)[^?& ]*/\1***/gI'
) | (
  trap '' TERM INT HUP
  exec /gameservers/_shared/mask-secrets ALCHEMY_PASSWORD ALCHEMY_ADMIN_SECRET
) | (
  # Ready line: the server logs "session created OK" when its Steam session
  # exists (direct-IP joins need that Steam login), but it loads the saved
  # world about 2 s later ("[SaveLoadPerf] DecodeSegmented", which a new
  # world logs too, before the session). Ready = both, in either order. A
  # failed session creation is retried by the server every
  # session_retry_seconds; ready waits for the one that works.
  trap '' TERM INT HUP
  session=0 world=0 ready=0
  while IFS= read -r line; do
    printf '%s\n' "$line"
    case "$line" in
      *"[ServerConfig] session created OK"*) session=1 ;;
      *"[SaveLoadPerf] DecodeSegmented:"*) world=1 ;;
    esac
    if [ "$ready" = 0 ] && [ "$session" = 1 ] && [ "$world" = 1 ]; then
      ready=1
      echo "Alchemy Factory server is ready: world loaded, accepting players on port $PORT/udp (Steam query port $QUERY_PORT/udp)"
    fi
  done
) &

set +e
wait "$SERVER_PID"
RC=$?
set -e
cleanup
sleep 1
echo "Alchemy Factory exited with code $RC"
exit "$RC"
