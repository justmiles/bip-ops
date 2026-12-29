#!/bin/bash
set -e

# Day of Dragons dedicated server (native Linux UE 5.2, Steam app 1088320).
# Ports (keep the same numbers outside: the server advertises both to Steam):
#   DAYOFDRAGONS_PORT        game port, advertised only (default 7777). The
#                            server uses SteamNetDriver: clients connect over
#                            Steam P2P (A2S rule CONMETHOD=P2P) through the
#                            query port's socket, and nothing binds this port.
#   DAYOFDRAGONS_QUERY_PORT  UDP Steam query + P2P traffic (default 27015)
#
# Settings live in Dragons/Saved/Config/LinuxServer/Game.ini under the section
# [/Game/_Dev/Runtime/Classes/DragonsGI.DragonsGI_C] (the older
# DragonsGameInstance section is not read). start.sh writes the whole file at
# every start from the DAYOFDRAGONS_* variables.
#
# Saving: the server saves only on its autosave timer (iAutoSaveSeconds). It
# has no console and no RCON, and SIGTERM ends it without a save, so a stop
# loses at most one autosave interval.

INSTALL=/game
BIN="$INSTALL/Dragons/Binaries/Linux/DragonsServer-Linux-Shipping"
if [ ! -x "$BIN" ]; then
  echo "Day of Dragons server binary missing: the install is incomplete" >&2
  exit 1
fi

SAVED="$INSTALL/Dragons/Saved"
CONF_DIR="$SAVED/Config/LinuxServer"
LOG_DIR="$SAVED/Logs"
LOG_FILE="$LOG_DIR/Dragons.log"
mkdir -p "$CONF_DIR" "$LOG_DIR" "$SAVED/SaveGames"

# Steamworks game server API loads steamclient.so from ~/.steam/sdk64.
mkdir -p "$HOME/.steam/sdk64"
ln -sf "$INSTALL/linux64/steamclient.so" "$HOME/.steam/sdk64/steamclient.so"

# A crash would otherwise pipe a core dump to the Nomad host.
ulimit -c 0

# --- settings ---------------------------------------------------------------
one_line() { printf '%s' "$1" | tr -d '\r\n'; }
int_or() { # value default min max
  local v="$1"
  if [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge "$3" ] && [ "$v" -le "$4" ]; then echo "$v"; else echo "$2"; fi
}
bool_or() { # value default -> True/False
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    true|1|yes) echo True ;;
    false|0|no) echo False ;;
    *) echo "$2" ;;
  esac
}

NAME="$(one_line "${DAYOFDRAGONS_SERVER_NAME:-BipOps Day of Dragons Server}")"
[ -n "$NAME" ] || NAME="BipOps Day of Dragons Server"
MAXPLAYERS="$(int_or "${DAYOFDRAGONS_MAX_PLAYERS:-}" 50 1 200)"
# Autosave: seconds, 60-3600. A stop cannot save (see above), so this is the
# most a stop or a crash can lose.
AUTOSAVE="$(int_or "${DAYOFDRAGONS_AUTOSAVE_SECONDS:-}" 60 60 3600)"
GROWTH="$(int_or "${DAYOFDRAGONS_GROWTH_MULTIPLIER:-}" 1 1 10)"
MAXCLANS="$(int_or "${DAYOFDRAGONS_MAX_CLANS:-}" 255 1 255)"
CLANMEMBERS="$(int_or "${DAYOFDRAGONS_MAX_CLAN_MEMBERS:-}" 1000 10 1000)"
ROLEPLAY="$(bool_or "${DAYOFDRAGONS_ROLEPLAY:-}" False)"
GROUPDAMAGE="$(bool_or "${DAYOFDRAGONS_GROUP_DAMAGE:-}" False)"
NOGROWTH="$(bool_or "${DAYOFDRAGONS_DISABLE_GROWTH:-}" False)"
NOCHAT="$(bool_or "${DAYOFDRAGONS_DISABLE_GLOBAL_CHAT:-}" False)"

# Each value above was read back on a running server: max players in the A2S
# reply, the autosave interval in the log ("Saving every N seconds"), and the
# clan, growth and switch values in the A2S rule SSI_s. Not written (no effect
# visible without a game client, JUST-78): sServerPassword (A2S, the Steam list
# and SSI_s all stay "no password"), sServerAdmins, sServerMOTD, bDisablePVP,
# iCorpseDespawnTime. bDisableDD stays off (it turns off cheat checks).
# iDailyRestartHour is left out: see the restart loop below.
umask 077
cat > "$CONF_DIR/Game.ini" <<EOF
[/Game/_Dev/Runtime/Classes/DragonsGI.DragonsGI_C]
iMaxPlayers=$MAXPLAYERS
iAutoSaveSeconds=$AUTOSAVE
iGrowthRateMultiplier=$GROWTH
iMaxClans=$MAXCLANS
iMaxClanMembers=$CLANMEMBERS
bRoleplay=$ROLEPLAY
bEnableGroupDamage=$GROUPDAMAGE
bDisableGrowth=$NOGROWTH
bDisableGlobalChat=$NOCHAT
EOF
umask 022

PORT="$(int_or "${DAYOFDRAGONS_PORT:-}" 7777 1 65535)"
QUERY_PORT="$(int_or "${DAYOFDRAGONS_QUERY_PORT:-}" 27015 1 65535)"
ARGS=(
  Dragons
  -log
  -MultiHome=0.0.0.0
  -Port="$PORT"
  -QueryPort="$QUERY_PORT"
  -SteamServerName="$NAME"
)

# stdout is block-buffered on a pipe (it stopped mid-boot for minutes): send
# it to /dev/null and follow the log file the server writes as it goes.
start_tail() {
  (trap '' TERM INT; exec tail -n +1 -F --pid="$1" "$LOG_FILE" 2>/dev/null) &
}

STOPPING=""
SERVER_PID=""

# A container stop (bip-stop-game) TERMs the server directly. It shuts the
# game down in about 2 s ("LogExit: Game engine shut down", no save) and then
# hangs for about 80 s in engine teardown (EOS WebRTC threads) before it exits.
# Nothing is written in that time, so once the engine is down (or after 10 s)
# KILL it instead of waiting.
on_stop() {
  STOPPING=1
  [ -n "$SERVER_PID" ] || return 0
  local deadline=$(( $(date +%s) + 10 ))
  while kill -0 "$SERVER_PID" 2>/dev/null && [ "$(date +%s)" -lt "$deadline" ]; do
    if grep -q "LogExit: Game engine shut down" "$LOG_FILE" 2>/dev/null; then
      sleep 0.5
      break
    fi
    sleep 0.25
  done
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "[stop] Day of Dragons engine is down: ending the process"
    kill -KILL "$SERVER_PID" 2>/dev/null || true
  fi
}
trap on_stop TERM INT

while :; do
  # The server renames the previous log to Dragons-backup-<date>.log at start;
  # move it away first so the tail never replays it, and keep a few.
  [ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$LOG_DIR/Dragons-prev-$(date +%Y.%m.%d-%H.%M.%S).log"
  ls -t "$LOG_DIR"/Dragons-prev-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f
  ls -t "$LOG_DIR"/Dragons-backup-*.log 2>/dev/null | tail -n +3 | xargs -r rm -f

  echo "Starting Day of Dragons Dedicated Server..."
  echo "+ $BIN ${ARGS[*]}"
  cd "$INSTALL"
  "$BIN" "${ARGS[@]}" >/dev/null 2>&1 &
  SERVER_PID=$!
  # Wait for this run's log file before following it.
  for _ in $(seq 1 100); do [ -f "$LOG_FILE" ] && break; sleep 0.1; done
  start_tail "$SERVER_PID"

  status=0
  wait "$SERVER_PID" || status=$?
  # A trapped signal interrupts the first wait; wait again for the real exit.
  while kill -0 "$SERVER_PID" 2>/dev/null; do wait "$SERVER_PID" || status=$?; done
  sleep 1
  if [ -n "$STOPPING" ]; then
    echo "Day of Dragons server stopped (exit $status)"
    exit 0
  fi
  # Should the server end by itself with status 0, start it again with the
  # same world instead of ending the container.
  if [ "$status" -eq 0 ]; then
    echo "Day of Dragons server exited by itself (exit 0): restarting"
    continue
  fi
  echo "Day of Dragons server exited with status $status" >&2
  exit "$status"
done
