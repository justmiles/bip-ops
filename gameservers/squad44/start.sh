#!/bin/bash
set -e

# Squad 44 (formerly Post Scriptum) dedicated server, Steam app 746200.
# Native Linux Unreal Engine 4.27 build, anonymous SteamCMD.
#   7787/udp  - game port (SQUAD44_PORT), advertised to clients
#   27165/udp - Steam query + Steam game-server socket (SQUAD44_QUERY_PORT)
#   21114/tcp - RCON (SQUAD44_RCON_PORT), only when SQUAD44_RCON_PASSWORD is set;
#               never published by the platform
# Settings live in /game/PostScriptum/ServerConfig (rendered by configure-game).

cd /game

CONFIG_DIR=/game/PostScriptum/ServerConfig
PORT="${SQUAD44_PORT:-7787}"
QUERY_PORT="${SQUAD44_QUERY_PORT:-27165}"
RCON_PORT="${SQUAD44_RCON_PORT:-21114}"
MAX_PLAYERS="${SQUAD44_MAX_PLAYERS:-80}"

# Steamworks looks for steamclient.so in ~/.steam/sdk64 on a headless host.
mkdir -p "$HOME/.steam/sdk64"
ln -sf /usr/lib/steamcmd/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"

# Map rotation: one layer name per line. Only replace the shipped list when set,
# so an empty value keeps the stock MapRotation.cfg.
if [ -n "${SQUAD44_MAP_ROTATION:-}" ]; then
  echo "$SQUAD44_MAP_ROTATION" | tr ',' '\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' \
    > "$CONFIG_DIR/MapRotation.cfg"
fi

ARGS=(
  Port="$PORT"
  QueryPort="$QUERY_PORT"
  FIXEDMAXPLAYERS="$MAX_PLAYERS"
  RANDOM="${SQUAD44_RANDOM_ROTATION:-ALWAYS}"
)
if [ -n "${SQUAD44_RCON_PASSWORD:-}" ]; then
  ARGS+=(RCONPORT="$RCON_PORT" RCONPASSWORD="$SQUAD44_RCON_PASSWORD")
fi
# shellcheck disable=SC2206
ARGS+=(${SQUAD44_EXTRA_ARGS:-} -log)

BIN=./PostScriptum/Binaries/Linux/PostScriptumServer
chmod +x "$BIN"

# The server handles SIGTERM itself (clean UE shutdown). Forward it explicitly so
# a stop from bip-stop-game also reaches it when only this script is signalled.
SERVER_PID=""
stop_server() {
  echo "Stopping Squad 44 server..."
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  exit 0
}
trap stop_server TERM INT

echo "Starting Squad 44 server: port=$PORT query=$QUERY_PORT max_players=$MAX_PLAYERS rcon=$([ -n "${SQUAD44_RCON_PASSWORD:-}" ] && echo "$RCON_PORT" || echo off)"
# UE logs its full command line, including RCONPASSWORD, and logs go to Loki.
# Mask it. sed ignores TERM so the server keeps a reader while it shuts down.
"$BIN" PostScriptum "${ARGS[@]}" \
  > >(trap "" TERM INT; exec sed -u -E 's/(RCONPASSWORD=)[^ ]*/\1***/Ig') 2>&1 &
SERVER_PID=$!
wait "$SERVER_PID"
