#!/bin/bash
set -e

# Terraria dedicated server launch script.
# install.sh puts the official Linux server in /game/server.
# configure-game renders /game/serverconfig.txt; worlds live in /game/worlds.
# Port: 7777/TCP (game, default)

cd /game
mkdir -p /game/worlds

# The server reads commands from its console. Feed it from a FIFO so it never
# sees EOF, and so this script can send "save" and "exit".
CONSOLE=/tmp/terraria-console
rm -f "$CONSOLE"
mkfifo "$CONSOLE"
exec 3<>"$CONSOLE"

SERVER_PID=""
stop_server() {
  echo "Saving world and stopping Terraria server..."
  echo "exit" >&3 || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" || true
  exit 0
}
trap stop_server TERM INT

# The vanilla server saves rarely on its own; send "save" periodically so backups
# and unclean stops keep recent progress. 0 disables.
AUTOSAVE_MINUTES="${TERRARIA_AUTOSAVE_MINUTES:-10}"
if [ "$AUTOSAVE_MINUTES" -gt 0 ] 2>/dev/null; then
  (
    while sleep "$((AUTOSAVE_MINUTES * 60))"; do
      echo "save" >&3
    done
  ) &
  AUTOSAVE_PID=$!
  trap 'kill "$AUTOSAVE_PID" 2>/dev/null || true' EXIT
fi

echo "Starting Terraria Dedicated Server..."
set -x
cd /game/server
# s6 and bip-stop-game send SIGTERM to every process, which would kill the
# server without saving. The server inherits SIGTERM/SIGINT as ignored; this
# script's trap turns the signal into "exit", which saves first.
(
  trap '' TERM INT
  exec ./TerrariaServer.bin.x86_64 -config /game/serverconfig.txt <&3
) &
SERVER_PID=$!
set +x
wait "$SERVER_PID"
