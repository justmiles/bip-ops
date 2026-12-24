#!/bin/bash
set -e

# Archean dedicated server launch script.
# SteamCMD installs the server (app 3557220) in /game/Archean-game. The server
# reads ../Archean-data/server/server.ini relative to its working directory, so
# all state (settings, admins, blacklist, worlds) lives in /game/Archean-data.
# Port: 8881 TCP and UDP (same number, game default)

DATA=/game/Archean-data/server
INI="$DATA/server.ini"
mkdir -p "$DATA"

# The server generates server.ini on first start and asks for the missing
# settings on its console (it loops forever on a closed stdin). Seed the file
# from the stock one the server writes (build 148) and set the keys BipOps
# manages on every start; other keys are left as the operator set them.
if [ ! -f "$INI" ]; then
  cp /gameservers/archean/config/server.default.ini "$INI"
fi

# set_ini <section> <key> <value>: replace "key = ..." in [section], or add it.
set_ini() {
  SECTION="$1" KEY="$2" VALUE="$3" perl -0pi -e '
    my ($s, $k, $v) = @ENV{qw(SECTION KEY VALUE)};
    $v =~ s/[\r\n]//g;
    unless (s/^\Q$k\E[ \t]*=.*$/$k = $v/m) {
      s/^\[\Q$s\E\][ \t]*\n/[$s]\n$k = $v\n/m or $_ .= "\n[$s]\n$k = $v\n";
    }
  ' "$INI"
}

yes_no() {
  case "${1,,}" in
  1 | true | yes | on) echo yes ;;
  *) echo no ;;
  esac
}

SERVER_NAME="${ARCHEAN_SERVER_NAME:-BipOps Archean Server}"
WORLD="${ARCHEAN_WORLD:-bipops}"
# World names become a directory name; keep them to safe characters.
WORLD="$(printf '%s' "$WORLD" | tr -c 'A-Za-z0-9_-' '_')"

set_ini server server_public_name "$SERVER_NAME"
set_ini server server_online "$(yes_no "${ARCHEAN_PUBLIC:-yes}")"
set_ini server accept_remote_connections yes
set_ini server max_simultaneous_players "${ARCHEAN_MAX_PLAYERS:-16}"
set_ini server password "${ARCHEAN_PASSWORD:-}"
set_ini game world "$WORLD"
set_ini networking listen_port "${ARCHEAN_PORT:-8881}"
set_ini performance auto_save_interval_seconds "${ARCHEAN_AUTOSAVE_SECONDS:-30}"
set_ini performance updates_per_second "${ARCHEAN_UPDATES_PER_SECOND:-25}"

# Admins are player (Steam64) IDs, one per line. Only written when set, so a
# file edited by hand survives restarts.
if [ -n "$ARCHEAN_ADMINS" ]; then
  printf '%s\n' "$ARCHEAN_ADMINS" | tr ',; ' '\n\n\n' | sed '/^$/d' >"$DATA/admins.txt"
fi

# -mode sets the game mode of the world, including an existing one.
case "${ARCHEAN_GAME_MODE:-adventure}" in
0 | creative | Creative) MODE=0 ;;
*) MODE=1 ;;
esac

# The server reads console commands from stdin. Feed it from a FIFO so it never
# sees EOF, and so this script can send "list" and "kill".
CONSOLE=/tmp/archean-console
rm -f "$CONSOLE"
mkfifo "$CONSOLE"
exec 3<>"$CONSOLE"

# Player count: Archean logs joins but not leaves. Ask the console for "list"
# and end the reply with an unknown command, whose error line marks the end.
# The output filter below swallows the reply and prints "BipOps players
# online: N" for svc-metrics. 0 disables polling.
POLL_SECONDS="${ARCHEAN_PLAYER_POLL_SECONDS:-30}"
POLL_PID=""
if [ "$POLL_SECONDS" -gt 0 ] 2>/dev/null; then
  (
    trap 'exit 0' TERM INT
    while sleep "$POLL_SECONDS"; do
      printf 'list\nbipops-list-end\n' >&3
    done
  ) &
  POLL_PID=$!
fi

SERVER_PID=""
stop_server() {
  echo "Saving world and stopping Archean server..."
  [ -n "$POLL_PID" ] && kill "$POLL_PID" 2>/dev/null || true
  # "kill" stops the server and saves the world ("World saved as '<world>'").
  echo "kill" >&3 || true
  for _ in $(seq 1 60); do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 0.5
  done
  kill -KILL "$SERVER_PID" 2>/dev/null || true
  exit 0
}
trap stop_server TERM INT

echo "Starting Archean Dedicated Server..."
cd /game/Archean-game
echo "+ ./Archean_server -mode $MODE (world '$WORLD')"
# s6 and bip-stop-game send SIGTERM to every process. The server saves on
# SIGTERM too but prints a crash-style stack trace, so it starts with TERM/INT
# blocked (survives exec) and this script's trap sends "kill" instead.
# The output filter ignores TERM so the stop messages still reach the log.
perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
  ./Archean_server -mode "$MODE" <&3 \
  > >(trap "" TERM INT; exec awk -W interactive '
    BEGIN { inlist = 0; last = -1; polls = 0 }
    $0 == "Connected players:" { inlist = 1; n = 0; next }
    $0 == "Unknown command '\''bipops-list-end'\''" {
      if (inlist) {
        # Print on change and every 20th poll (10 min at 30s) so the latest
        # count is never far back in the log.
        if (n != last || polls % 20 == 0) { print "BipOps players online: " n; fflush() }
        last = n; polls++; inlist = 0
      }
      next
    }
    inlist && $0 == "No player connected" { next }
    inlist && /^[ \t]+[^ \t]/ { n++; next }
    { print; fflush() }
  ') 2>&1 &
SERVER_PID=$!
wait "$SERVER_PID"
