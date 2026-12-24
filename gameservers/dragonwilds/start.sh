#!/bin/bash
set -e

# RuneScape: Dragonwilds dedicated server (native Linux, Unreal Engine 5).
# https://dragonwilds.runescape.com/news/how-to-dedicated-servers
#   7777/udp - game (DRAGONWILDS_PORT). Players find the server by its world
#              name in the Public tab (Epic Online Services) or join directly.

cd /game

PORT="${DRAGONWILDS_PORT:-7777}"
MAX_PLAYERS="${DRAGONWILDS_MAX_PLAYERS:-6}"
AUTOSAVE_MINUTES="${DRAGONWILDS_AUTOSAVE_MINUTES:-2}"
SERVER_NAME="${DRAGONWILDS_SERVER_NAME:-BipOps}"
WORLD_NAME="${DRAGONWILDS_WORLD_NAME:-BipOps World}"
INI_DIR=/game/RSDragonwilds/Saved/Config/LinuxServer
INI="$INI_DIR/DedicatedServer.ini"
SECTION='[/Script/Dominion.DedicatedServerSettings]'

# Without an owner id the server boots, logs "Dedicated Server cannot continue
# due to DedicatedServer.ini configuration" and never opens the world. Fail
# loudly instead. The id is the player id at the bottom of the in-game Settings menu.
OWNER_ID="$(echo -n "${DRAGONWILDS_OWNER_ID:-}" | tr -d '[:space:]')"
if ! [[ "$OWNER_ID" =~ ^[A-Za-z0-9]{32}$ ]]; then
  echo "ERROR: DRAGONWILDS_OWNER_ID must be your 32-character Player ID, copied from the"
  echo "bottom of the Settings menu in RuneScape: Dragonwilds. Set it and restart the server."
  exit 1
fi
if ! [[ "$MAX_PLAYERS" =~ ^[1-6]$ ]]; then
  echo "DRAGONWILDS_MAX_PLAYERS must be 1-6 (got '$MAX_PLAYERS'), using 6"
  MAX_PLAYERS=6
fi
if ! [[ "$AUTOSAVE_MINUTES" =~ ^[1-9][0-9]*$ ]]; then
  echo "DRAGONWILDS_AUTOSAVE_MINUTES must be a whole number of minutes (got '$AUTOSAVE_MINUTES'), using 2"
  AUTOSAVE_MINUTES=2
fi
if [ "${#SERVER_NAME}" -gt 16 ]; then
  echo "DRAGONWILDS_SERVER_NAME is longer than 16 characters, truncating"
  SERVER_NAME="${SERVER_NAME:0:16}"
fi
if [ "${#WORLD_NAME}" -gt 32 ]; then
  echo "DRAGONWILDS_WORLD_NAME is longer than 32 characters, truncating"
  WORLD_NAME="${WORLD_NAME:0:32}"
fi

# Anyone with the admin password can open Server Management in game. The game
# requires one; if none is set, generate one and keep it on the game volume.
ADMIN_PASSWORD="${DRAGONWILDS_ADMIN_PASSWORD:-}"
if [ -z "$ADMIN_PASSWORD" ]; then
  ADMIN_FILE=/game/.dragonwilds-admin-password
  [ -s "$ADMIN_FILE" ] || (umask 077; head -c 18 /dev/urandom | base64 | tr -d '/+=' > "$ADMIN_FILE")
  ADMIN_PASSWORD="$(cat "$ADMIN_FILE")"
  echo "DRAGONWILDS_ADMIN_PASSWORD is not set; using the generated password in $ADMIN_FILE"
fi

# Merge the managed keys into DedicatedServer.ini. The server writes its own
# keys to this file (ServerGuid, AdminList of players who used the admin
# password, PlatformPolicy), so it is edited in place, never re-rendered.
# Values travel through the environment so awk does not interpret escapes.
mkdir -p "$INI_DIR"
[ -f "$INI" ] || printf '%s\n' "$SECTION" > "$INI"
TMP="$(mktemp "$INI_DIR/.DedicatedServer.ini.XXXXXX")"
K_OwnerId="$OWNER_ID" \
K_ServerName="$SERVER_NAME" \
K_DefaultWorldName="$WORLD_NAME" \
K_AdminPassword="$ADMIN_PASSWORD" \
K_WorldPassword="${DRAGONWILDS_WORLD_PASSWORD:-}" \
SECTION="$SECTION" awk '
  function flush(   k) {
    for (k in want) if (!(k in done)) print k "=" want[k]
    flushed = 1
  }
  BEGIN {
    split("OwnerId ServerName DefaultWorldName AdminPassword WorldPassword", keys, " ")
    for (i in keys) want[keys[i]] = ENVIRON["K_" keys[i]]
  }
  $0 == ENVIRON["SECTION"] { insec = 1; seen = 1; print; next }
  /^\[/ { if (insec && !flushed) flush(); insec = 0; print; next }
  insec {
    k = $0; sub(/=.*/, "", k)
    if (k in want) { if (!(k in done)) { print k "=" want[k]; done[k] = 1 }; next }
    if ($0 == "" && !flushed) flush()
  }
  { print }
  END {
    if (!seen) print ENVIRON["SECTION"]
    if (!flushed) flush()
  }
' "$INI" > "$TMP"
chmod 600 "$TMP"
mv -f "$TMP" "$INI"

BIN=./RSDragonwilds/Binaries/Linux/RSDragonwildsServer-Linux-Shipping
chmod +x "$BIN"

ARGS=(
  -log
  -port="$PORT"
  "-ini:Game:[/Script/Engine.GameSession]:MaxPlayers=$MAX_PLAYERS"
  # World autosave interval. The server does not save on SIGTERM, so this is
  # the most progress a stop can lose. The stock value is 5.
  "-ini:Engine:[ConsoleVariables]:dom.StateSaveFrequencyMins=$AUTOSAVE_MINUTES"
)
# shellcheck disable=SC2206
ARGS+=(${DRAGONWILDS_EXTRA_ARGS:-})

echo "Starting RuneScape: Dragonwilds server: port=$PORT max_players=$MAX_PLAYERS world='$WORLD_NAME' autosave=${AUTOSAVE_MINUTES}m"
exec "$BIN" "${ARGS[@]}"
