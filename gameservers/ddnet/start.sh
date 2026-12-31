#!/bin/bash
set -e

# DDNet dedicated server launch script.
#
# install.sh puts the official Linux build (server + data only) in /game/ddnet, replaced as a
# whole on an update. Everything the server writes lives in its user dir: with
# XDG_DATA_HOME=/game/ddnet-data that is /game/ddnet-data/ddnet. Layout of the backupdir
# /game/ddnet-data:
#   ddnet/                        the server's user dir (not backed up): autoexec_server.cfg
#                                 (written here at every start; the server reads it before the
#                                 stock one, which install.sh removes), the live ranks database
#                                 ddnet-server.sqlite (SQLite in WAL mode, with -wal and -shm)
#   bipops-ranks/ddnet-server.sqlite   a consistent copy of the ranks database, the one the
#                                 backups hold
#   .ranks-version                the newest DDNet version that used the ranks database
#
# Ranks copies: while the server runs, the manager takes a consistent copy with SQLite's
# online backup API within 30 s of every change (the server waits on a lock
# forever instead of failing, so a copy never breaks it). After a stop the server has closed
# the database and the copy is taken at once. A copy that differs from the one this script
# wrote last came from a restore and becomes the live database at the next start.
#
# Port: UDP $DDNET_PORT (default 8303), set explicitly (port 0 would pick 8303-8310 itself).
# Ready: the manager asks the server for its info over UDP (what the in-game browser does)
# until it answers, which it does only once the map is loaded and it takes players, then prints
# "[bipops] DDNet server ready". It asks again every 30 s and prints
# "[bipops] Players online: N" from the reply (every connected client, dummies included). Every
# line the server prints starts with a timestamp, so no player text can fake these lines.
# Stop: the server shuts down cleanly on the FIRST SIGTERM (kicks players, closes the
# database, ~0.2 s) and resets the handler, so a second TERM would kill it mid-shutdown.
# bip-stop-game already sends one TERM to every process; the trap only sends one when the
# server is still running a few seconds later.

GAME=/game/ddnet
DATA=/game/ddnet-data
USERDIR="$DATA/ddnet"
LIVE="$USERDIR/ddnet-server.sqlite"
COPY_DIR="$DATA/bipops-ranks"
COPY="$COPY_DIR/ddnet-server.sqlite"
COPY_MARK="$DATA/.bipops-ranks-stat"
COPY_TMP=/game/.ddnet-ranks-copy
DIR=/gameservers/ddnet
RUN=/tmp/ddnet-run

log() { echo "[bipops] $*"; }

version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

cd /game

# --- Install check (update-game ignores install.sh's exit status) ----------------------
VERSION=""
[ -x "$GAME/DDNet-Server" ] && [ -f "$GAME/.bipops-version" ] && VERSION=$(tr -dc '0-9.' <"$GAME/.bipops-version")
if [ -z "$VERSION" ]; then
  log "ERROR: DDNet is not installed in $GAME (see the install log above)."
  exit 1
fi

mkdir -p "$USERDIR" "$COPY_DIR"
chmod 700 "$DATA" "$USERDIR"
rm -rf "$COPY_TMP" "$RUN"
mkdir -p "$RUN"
chmod 700 "$RUN"

# --- Ranks copy and restore ---------------------------------------------------------
copy_stat() { stat -c '%i %s %Y' "$COPY" 2>/dev/null || true; }
mark_copy() { copy_stat >"$COPY_MARK"; }

if [ -f "$COPY" ] && [ "$(copy_stat)" != "$(cat "$COPY_MARK" 2>/dev/null)" ]; then
  # Not the copy this script made last: it came from a restore (or by hand).
  if python3 -I "$DIR/ranks-copy.py" check "$COPY"; then
    if [ -f "$LIVE" ]; then
      mkdir -p /game/.ddnet-ranks-before-restore
      mv -f "$LIVE" /game/.ddnet-ranks-before-restore/ddnet-server.sqlite
    fi
    rm -f "$LIVE-wal" "$LIVE-shm"
    cp -p "$COPY" "$LIVE.tmp"
    mv -f "$LIVE.tmp" "$LIVE"
    mark_copy
    log "Restored ranks loaded from the backup (the replaced database is in /game/.ddnet-ranks-before-restore)."
  else
    log "WARNING: the ranks copy in $COPY_DIR fails SQLite's integrity check; keeping the live database."
  fi
fi
[ -f "$LIVE" ] || rm -f "$LIVE-wal" "$LIVE-shm"

# Never let an older server open a ranks database a newer one has used. install.sh already
# refuses the download; this covers a restore or a manual change.
RANKS_VERSION=""
[ -f "$DATA/.ranks-version" ] && RANKS_VERSION=$(tr -dc '0-9.' <"$DATA/.ranks-version")
if [ -f "$LIVE" ] && [ -n "$RANKS_VERSION" ] && version_lt "$VERSION" "$RANKS_VERSION"; then
  log "ERROR: DDNet $VERSION is installed, but the ranks database was last used by DDNet $RANKS_VERSION."
  log "ERROR: An older version must not open it. Set the DDNet version to stable or $RANKS_VERSION or newer."
  exit 1
fi
if [ -z "$RANKS_VERSION" ] || version_lt "$RANKS_VERSION" "$VERSION"; then
  echo "$VERSION" >"$DATA/.ranks-version"
fi

# --- Settings -----------------------------------------------------------------------------
python3 -I "$DIR/ddnet-config.py" "$USERDIR/autoexec_server.cfg" "$RUN/admin-password"
PORT="${DDNET_PORT:-8303}"
[[ "$PORT" =~ ^[0-9]{1,5}$ ]] && [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || PORT=8303
log "DDNet $VERSION"

# --- Ranks copies while running ---------------------------------------------------------
copy_once() {
  rm -rf "$COPY_TMP"
  mkdir -p "$COPY_TMP"
  if python3 -I "$DIR/ranks-copy.py" copy "$LIVE" "$COPY_TMP/ddnet-server.sqlite"; then
    mv -f "$COPY_TMP/ddnet-server.sqlite" "$COPY"
    mark_copy
    rm -rf "$COPY_TMP"
    return 0
  fi
  rm -rf "$COPY_TMP"
  return 1
}

SERVER_PID=""
MANAGER_PID=""

# Manager: ready line once the server answers an info request, then every 30 s the player count
# (printed on change and every 10 minutes) and a ranks copy when the database changed. There is
# no pre-backup hook, so a backup holds the copy from at most ~30 s before it.
manager() {
  trap 'exit 0' TERM INT
  local info n last=-1 polls=0 stamp="" now
  until info=$(python3 -I "$DIR/ddnet-info.py" 127.0.0.1 "$PORT"); do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 2
  done
  log "DDNet server ready: map ${info#*map=}, players can join on UDP port $PORT"
  while true; do
    if info=$(python3 -I "$DIR/ddnet-info.py" 127.0.0.1 "$PORT"); then
      n="${info#clients=}"
      n="${n%% *}"
      if [ "$n" != "$last" ] || [ $((polls % 20)) -eq 0 ]; then
        log "Players online: $n"
      fi
      last="$n"
      polls=$((polls + 1))
    fi
    if [ -f "$LIVE" ]; then
      now=$(stat -c '%s %Y' "$LIVE" "$LIVE-wal" 2>/dev/null | tr '\n' ' ')
      if [ "$now" != "$stamp" ] || [ ! -f "$COPY" ]; then
        copy_once && stamp="$now"
      fi
    fi
    sleep 30 &
    wait $! || true
  done
}

final_copy() {
  [ -f "$LIVE" ] || return 0
  if copy_once; then
    log "Ranks copy for the backup written."
  else
    log "WARNING: the ranks copy failed; the backup keeps the previous copy."
  fi
}

stop_server() {
  trap '' TERM INT
  log "Stop requested."
  [ -n "$MANAGER_PID" ] && kill -TERM "$MANAGER_PID" 2>/dev/null || true
  if [ -n "$SERVER_PID" ]; then
    # bip-stop-game sent the server its TERM too: give it 3 s before sending our own.
    for _ in $(seq 1 30); do
      kill -0 "$SERVER_PID" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$SERVER_PID" 2>/dev/null; then
      kill -TERM "$SERVER_PID" 2>/dev/null || true
    fi
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  [ -n "$MANAGER_PID" ] && wait "$MANAGER_PID" 2>/dev/null || true
  final_copy
  log "DDNet stopped."
  exit 0
}
trap stop_server TERM INT

ulimit -c 0
cd "$GAME"
export XDG_DATA_HOME="$DATA"
log "+ DDNet-Server (config $USERDIR/autoexec_server.cfg)"
# The admin and join passwords are never printed by the server; mask-secrets hides them
# should any line carry one.
DDNET_ADMIN_PASSWORD=$(cat "$RUN/admin-password")
export DDNET_ADMIN_PASSWORD DDNET_PASSWORD DDNET_RCON_MOD_PASSWORD
/gameservers/_shared/run-masked.sh DDNET_ADMIN_PASSWORD DDNET_PASSWORD DDNET_RCON_MOD_PASSWORD -- ./DDNet-Server &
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
log "DDNet exited on its own (code $STATUS)."
final_copy
exit "$STATUS"
