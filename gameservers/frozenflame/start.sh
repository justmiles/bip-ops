#!/bin/bash
set -e

# Frozen Flame dedicated server (native Linux, Unreal Engine 4).
# https://github.com/DreamsideInteractive/FrozenFlameServer
#   7777/udp  - game (FROZENFLAME_PORT)
#   25575/udp - Steam query (FROZENFLAME_QUERY_PORT)
#   27015/tcp - RCON (FROZENFLAME_RCON_PORT); login is "admin:<password>"
# Note the query and RCON ports are the reverse of the usual Source defaults.

cd /game

PORT="${FROZENFLAME_PORT:-7777}"
QUERY_PORT="${FROZENFLAME_QUERY_PORT:-25575}"
RCON_PORT="${FROZENFLAME_RCON_PORT:-27015}"
# svc-metrics reads the same variable, so the player count needs it set.
export FROZENFLAME_RCON_PASSWORD="${FROZENFLAME_RCON_PASSWORD:-bipops}"

ARGS=(
  FrozenFlame
  -log
  -MetaGameServerName="${FROZENFLAME_SERVER_NAME:-BipOps Frozen Flame Server}"
  -Port="$PORT"
  -queryPort="$QUERY_PORT"
  -RconPort="$RCON_PORT"
  -RconPassword="$FROZENFLAME_RCON_PASSWORD"
)
if [ "${FROZENFLAME_NO_EAC:-false}" = "true" ]; then
  ARGS+=(-noeac)
fi
# shellcheck disable=SC2206
ARGS+=(${FROZENFLAME_EXTRA_ARGS:-})

# The server does not save on SIGTERM, and Unreal installs its own SIGTERM
# handler, so an inherited "ignore" does not survive exec. s6 and bip-stop-game
# SIGTERM every bipops process; start the server with TERM/INT *blocked* so the
# signal stays pending, and let this script save over RCON and shut it down.
SERVER_PID=""
stop_server() {
  echo "Saving world and stopping Frozen Flame server..."
  svc-metrics rcon Admin_SaveAll || echo "RCON save failed"
  svc-metrics rcon Admin_Shutdown || true
  for _ in $(seq 1 30); do
    kill -0 "$SERVER_PID" 2>/dev/null || exit 0
    sleep 1
  done
  kill -KILL "$SERVER_PID" 2>/dev/null || true
  exit 0
}
trap stop_server TERM INT

chmod +x ./FrozenFlame/Binaries/Linux/FrozenFlameServer-Linux-Shipping
echo "Starting Frozen Flame server: port=$PORT query=$QUERY_PORT rcon=$RCON_PORT"
# The server logs its RCON password on start ("Rcon Server ON: (1, port, pw)"); mask it.
# sed ignores TERM too, so the server keeps a reader while it saves and exits.
perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
  ./FrozenFlame/Binaries/Linux/FrozenFlameServer-Linux-Shipping "${ARGS[@]}" \
  > >(trap "" TERM INT; exec sed -u -E -e 's/(Rcon Server ON: \([0-9]+, [0-9]+, )[^)]*\)/\1***)/' -e 's/(-RconPassword=)[^ ]*/\1***/') 2>&1 &
SERVER_PID=$!
wait "$SERVER_PID"
