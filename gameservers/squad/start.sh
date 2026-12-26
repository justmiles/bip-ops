#!/bin/bash
set -e

# Squad dedicated server, Steam app 403240.
# Native 64-bit Linux Unreal Engine 5 build, anonymous SteamCMD (~14 GB).
#   7787/udp  - game port (SQUAD_PORT), advertised to clients
#   27165/udp - Steam query port (SQUAD_QUERY_PORT)
#   15000/udp - beacon port (SQUAD_BEACON_PORT)
#   21114/tcp - RCON (SQUAD_RCON_PORT): 127.0.0.1 only unless SQUAD_RCON_PASSWORD
#               is set
# Settings live in /game/SquadGame/ServerConfig (rendered by configure-game).

cd /game
ulimit -c 0

CONFIG_DIR=/game/SquadGame/ServerConfig
BIN=/game/SquadGame/Binaries/Linux/SquadGameServer
PORT="${SQUAD_PORT:-7787}"
QUERY_PORT="${SQUAD_QUERY_PORT:-27165}"
BEACON_PORT="${SQUAD_BEACON_PORT:-15000}"
RCON_PORT="${SQUAD_RCON_PORT:-21114}"
MAX_PLAYERS="${SQUAD_MAX_PLAYERS:-100}"

# update-game does not stop the boot when SteamCMD fails, so check here that
# the install is complete before launching a half-downloaded server.
manifest=/game/steamapps/appmanifest_403240.acf
if [ ! -f "$manifest" ] || ! grep -qE '"StateFlags"[[:space:]]+"4"' "$manifest" \
  || [ ! -s "$BIN" ] || [ "$(stat -c %s "$BIN")" -lt 100000000 ] \
  || [ ! -d /game/SquadGame/Content/Paks ]; then
  echo "ERROR: the Squad server install in /game is incomplete (SteamCMD app 403240 did not finish)." >&2
  echo "ERROR: manifest=$( [ -f "$manifest" ] && grep -oE '"StateFlags"[[:space:]]+"[0-9]+"' "$manifest" || echo missing) binary=$( [ -f "$BIN" ] && stat -c %s "$BIN" || echo missing)" >&2
  echo "ERROR: restart the server to retry the download." >&2
  exit 1
fi

# Steamworks looks for steamclient.so in ~/.steam/sdk64 on a headless host.
mkdir -p "$HOME/.steam/sdk64"
ln -sf /usr/lib/steamcmd/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"

# Layer rotation: one layer id per line. Only replace the file when set, so an
# empty value keeps the current LayerRotation.cfg (Server.cfg then uses the
# stock LevelRotation.cfg).
if [ -n "${SQUAD_MAP_ROTATION:-}" ]; then
  echo "$SQUAD_MAP_ROTATION" | tr ',' '\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' \
    > "$CONFIG_DIR/LayerRotation.cfg"
fi

ARGS=(
  Port="$PORT"
  QueryPort="$QUERY_PORT"
  BeaconPort="$BEACON_PORT"
  FIXEDMAXPLAYERS="$MAX_PLAYERS"
)

# Remote console. Squad does not answer Steam A2S, so svc-metrics reads the
# player count over the console, and the join password can only be set with the
# AdminSetServerPassword console command (there is no config key for it).
# Without SQUAD_RCON_PASSWORD the console listens on 127.0.0.1 only, with a
# random password made at each launch: nothing outside the container can reach
# it. With SQUAD_RCON_PASSWORD it listens on all interfaces with that password.
# Rcon.cfg is rendered with an empty Password, so no default is ever left.
if [ -n "${SQUAD_RCON_PASSWORD:-}" ]; then
  BIPOPS_SQUAD_RCON_SECRET="$SQUAD_RCON_PASSWORD"
  ARGS+=(RCONIP=0.0.0.0)
  RCON_STATE="$RCON_PORT"
else
  BIPOPS_SQUAD_RCON_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  ARGS+=(RCONIP=127.0.0.1)
  RCON_STATE="local only"
fi
export BIPOPS_SQUAD_RCON_SECRET
ARGS+=(RCONPORT="$RCON_PORT" RCONPASSWORD="$BIPOPS_SQUAD_RCON_SECRET")
# svc-metrics (a separate root service) reads it from here; see .bip-ops.yaml.
RCON_SECRET_FILE=/home/bipops/.bipops-rcon-secret
(umask 077; printf '%s\n' "$BIPOPS_SQUAD_RCON_SECRET" > "$RCON_SECRET_FILE")
# shellcheck disable=SC2206
ARGS+=(${SQUAD_EXTRA_ARGS:-} -log)

chmod +x "$BIN"

# Keeps the join password set. Squad has no config key for it, takes it only
# once its online session exists (a password set earlier is dropped), and
# clears it on every layer change. So check ShowServerInfo every 10 seconds
# and set it again whenever "Password_b" is false on a loaded map. Leaves a
# window of up to 10 seconds after each map change.
keep_password() {
  local info was_set=""
  while sleep 10; do
    info="$(svc-metrics rcon ShowServerInfo 2>/dev/null)" || continue
    case "$info" in
      *'"Password_b":true'*) continue ;;
      *'"Password_b":false'*) ;;
      *) continue ;;
    esac
    case "$info" in *'"MapName_s":"Unknown"'*) continue ;; esac
    if svc-metrics rcon AdminSetServerPassword "$SQUAD_PASSWORD" >/dev/null 2>&1; then
      [ -z "$was_set" ] && echo "BipOps: join password set"
      was_set=1
    else
      echo "BipOps: WARNING: could not set the join password" >&2
    fi
  done
}

# The server handles SIGTERM itself (clean UE shutdown). Forward it explicitly
# so a stop from bip-stop-game also reaches it when only this script is
# signalled.
SERVER_PID=""
PW_PID=""
stop_server() {
  echo "Stopping Squad server..."
  [ -n "$PW_PID" ] && kill "$PW_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  exit 0
}
trap stop_server TERM INT

echo "Starting Squad server: port=$PORT query=$QUERY_PORT beacon=$BEACON_PORT max_players=$MAX_PLAYERS rcon=$RCON_STATE password=$([ -n "${SQUAD_PASSWORD:-}" ] && echo yes || echo no)"
# UE logs its full command line, including RCONPASSWORD, and logs go to Loki.
# run-masked.sh replaces every secret value with *** in all output.
/gameservers/_shared/run-masked.sh SQUAD_RCON_PASSWORD SQUAD_PASSWORD BIPOPS_SQUAD_RCON_SECRET -- \
  "$BIN" SquadGame "${ARGS[@]}" &
SERVER_PID=$!

if [ -n "${SQUAD_PASSWORD:-}" ]; then
  keep_password &
  PW_PID=$!
fi

wait "$SERVER_PID"
