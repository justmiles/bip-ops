#!/bin/bash
set -e

# Xonotic dedicated server launch script.
#
# install.sh puts the official release's Linux server (binary + game and map data) in
# /game/xonotic, replaced as a whole on an update. Everything kept lives in the server's user
# dir /game/xonotic-data (-userdir), the backupdir:
#   key_0.d0si, key_0-public-fp.txt   the server's own crypto key (its identity for players),
#                                     made by the server at its first start
#   data/data/server.db               race/CTS records and other game records, written by the
#                                     server at every map change and at quit
#   bans.txt                          the ban list (see below)
#   data/server.cfg                   written here at every start from the settings (not
#                                     backed up: it holds the admin password)
#
# Bans: Xonotic keeps its bans in the setting g_banned_list, and a dedicated server never
# writes its config.cfg, so bans would be lost at every restart. Every 30 s and at stop this
# script types "echo BIPOPSBANS <nonce> $g_banned_list" on the console; xonotic-filter.pl
# takes that line out of the log and writes the list to bans.txt, and xonotic-config.py puts it
# back into server.cfg at the next start. The nonce is made per launch, so no chat line can
# write the file.
#
# Console: the server reads console commands on stdin, fed from a private FIFO.
# Stop: the engine has no SIGTERM handler (a TERM kills it at once and nothing is saved), so
# the server runs with TERM and INT ignored (an inherited ignore survives exec; the engine sets
# no handler of its own) and the stop trap saves the bans and types "quit", which writes the
# records and exits in well under a second.
# Ready and players: the manager asks the server for its info over UDP ("getinfo", what the
# server browser sends) until it answers with a running match on a real map, then prints
# "[bipops] Xonotic server ready". It asks again every 30 s and prints
# "[bipops] Players online: N" (connected clients minus bots, both counted by the engine).
# Server output that starts with "[bipops" (chat lines start with the player's name) is
# indented by one space by xonotic-filter.pl, so no player can fake those lines.

GAME=/game/xonotic
DATA=/game/xonotic-data
DIR=/gameservers/xonotic
RUN=/tmp/xonotic-run
FIFO="$RUN/console"
BANS="$DATA/bans.txt"

log() { echo "[bipops] $*"; }

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$GAME/xonotic-linux64-dedicated" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9.' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: Xonotic is not installed in $GAME (see the install log above)."
  exit 1
fi

mkdir -p "$DATA/data"
chmod 700 "$DATA"
rm -rf "$RUN"
mkdir -p "$RUN"
chmod 700 "$RUN"
rm -f "$DATA/lock" "$BANS.tmp"

# --- Settings -----------------------------------------------------------------------------
python3 -I "$DIR/xonotic-config.py" "$DATA/data/server.cfg" "$BANS"
PORT="${XONOTIC_PORT:-26000}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=26000
log "Xonotic $VERSION"

XONOTIC_BANS_NONCE=$(head -c 18 /dev/urandom | od -An -tx1 | tr -dc '0-9a-f')
export XONOTIC_BANS_NONCE

# Console commands go through fd 3 (the FIFO, held open by this script).
save_bans() { echo "echo BIPOPSBANS $XONOTIC_BANS_NONCE \$g_banned_list" >&3; }

SERVER_PID=""
MANAGER_PID=""

# Manager: ready line once the server answers an info request on a real map, then every 30 s
# the player count (printed on change and every 10 minutes) and a ban list save.
manager() {
  trap 'exit 0' TERM INT
  local info n last=-1 polls=0
  until info=$(python3 -I "$DIR/xonotic-info.py" 127.0.0.1 "$PORT"); do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 2
  done
  log "Xonotic server ready: ${info#* map=}, players can join on UDP port $PORT"
  while true; do
    if info=$(python3 -I "$DIR/xonotic-info.py" 127.0.0.1 "$PORT"); then
      n="${info#players=}"
      n="${n%% *}"
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    fi
    save_bans
    sleep 30 &
    wait $! || true
  done
}

stop_server() {
  trap '' TERM INT
  log "Stop requested."
  [ -n "$MANAGER_PID" ] && kill -TERM "$MANAGER_PID" 2>/dev/null || true
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    local before
    before=$(stat -c %Y.%i "$BANS" 2>/dev/null || true)
    save_bans
    # The server answers within a frame; give the filter up to 1 s to write the file.
    for _ in $(seq 1 10); do
      [ "$(stat -c %Y.%i "$BANS" 2>/dev/null || true)" != "$before" ] && break
      sleep 0.1
    done
    echo "quit" >&3
    for _ in $(seq 1 80); do
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$SERVER_PID" 2>/dev/null; then
      log "WARNING: the server did not quit within 8 s; killing it (records since the last map change are lost)."
      kill -KILL "$SERVER_PID" 2>/dev/null || true
    fi
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  [ -n "$MANAGER_PID" ] && wait "$MANAGER_PID" 2>/dev/null || true
  log "Xonotic stopped."
  exit 0
}
trap stop_server TERM INT

ulimit -c 0
mkfifo -m 600 "$FIFO"
exec 3<>"$FIFO"
cd "$GAME"
export XONOTIC_ADMIN_PASSWORD
# libcurl is turned off on the command line: the stock startup config asks Xonotic's key
# server (ca.xonotic.org) to sign the server key before server.cfg runs.
(
  trap '' TERM INT
  exec /gameservers/_shared/run-masked.sh XONOTIC_ADMIN_PASSWORD -- \
    ./xonotic-linux64-dedicated -userdir "$DATA" +set cl_curl_enabled 0 +set sys_colortranslation 0 \
    +serverconfig server.cfg <&3
) > >(exec perl "$DIR/xonotic-filter.pl" "$BANS") 2>&1 &
SERVER_PID=$!
manager &
MANAGER_PID=$!

set +e
wait "$SERVER_PID"
STATUS=$?
while kill -0 "$SERVER_PID" 2>/dev/null; do
  wait "$SERVER_PID"
  STATUS=$?
done
kill -TERM "$MANAGER_PID" 2>/dev/null
wait "$MANAGER_PID" 2>/dev/null
log "Xonotic exited on its own (code $STATUS)."
exit "$STATUS"
