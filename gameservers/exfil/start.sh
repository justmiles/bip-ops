#!/bin/bash
set -e

# EXFIL dedicated server (native Linux UE 5, Steam app 3093190).
# Ports (keep the same numbers outside: the server advertises both to Steam):
#   EXFIL_PORT        game port, advertised only (default 7777). The server
#                     uses SteamSocketsNetDriver: clients connect over Steam
#                     P2P (A2S rule CONMETHOD=P2P, P2PPORT=<this>), and nothing
#                     binds this port.
#   EXFIL_QUERY_PORT  UDP Steam query (default 27015)
# The status API (-apiport) stays on 127.0.0.1:3000 inside the container.
#
# Settings are JSON files the server reads at start and writes itself:
#   Exfil/Saved/ServerSettings/DedicatedSettings.JSON  name, password, slots
#   Exfil/Saved/ServerSettings/AdminSettings.JSON      AdminList, BanList, VIP
#   Exfil/Saved/ServerSettings/ServerSettings.JSON     lobby/vote/AFK rules
#   Exfil/Saved/MatchSettings/Missions/*.JSON          one file per mission
#   Exfil/Saved/MatchSettings/Rotations/Mission Rotation.JSON
# start.sh sets only ServerName, ServerPassword and MaxPlayerCount (and the
# rotation when EXFIL_GAME_MODE picks a mode). Every other key and file is
# left as the server or an admin saved it.
#
# Saving: there is no world. SIGTERM ends the server cleanly in about 1 s.

INSTALL=/game
BIN="$INSTALL/Exfil/Binaries/Linux/ExfilServer-Linux-Shipping"
if [ ! -x "$BIN" ]; then
  echo "EXFIL server binary missing: the install is incomplete" >&2
  exit 1
fi

SAVED="$INSTALL/Exfil/Saved"
SETTINGS="$SAVED/ServerSettings"
ROTATIONS="$SAVED/MatchSettings/Rotations"
LOG_DIR="$SAVED/Logs"
LOG_FILE="$LOG_DIR/Exfil.log"
mkdir -p "$SETTINGS" "$ROTATIONS" "$LOG_DIR"

# A crash would otherwise pipe a core dump to the Nomad host.
ulimit -c 0

# --- settings ---------------------------------------------------------------
one_line() { printf '%s' "$1" | tr -d '\r\n'; }
int_or() { # value default min max
  local v="$1"
  if [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge "$3" ] && [ "$v" -le "$4" ]; then echo "$v"; else echo "$2"; fi
}

NAME="$(one_line "${EXFIL_SERVER_NAME:-BipOps EXFIL Server}")"
[ -n "$NAME" ] || NAME="BipOps EXFIL Server"
PASSWORD="$(one_line "${EXFIL_SERVER_PASSWORD:-}")"
# Four teams of eight.
MAXPLAYERS="$(int_or "${EXFIL_MAX_PLAYERS:-}" 32 1 32)"

# Set keys in a JSON settings file, keeping every other key. A file that is not
# valid JSON (a bad hand edit) is moved aside so the server starts.
json_set() { # file jq-filter jq-args...
  local file="$1" filter="$2"
  shift 2
  if [ -s "$file" ] && ! jq -e . "$file" >/dev/null 2>&1; then
    echo "EXFIL: $(basename "$file") is not valid JSON: moved to $(basename "$file").broken"
    mv -f "$file" "$file.broken"
  fi
  [ -s "$file" ] || echo '{}' > "$file"
  jq "$@" "$filter" "$file" > "$file.tmp"
  cat "$file.tmp" > "$file"
  rm -f "$file.tmp"
}

# Each value was read back on a running server (JUST-84): the name and slots in
# the A2S reply, the password as the A2S rule Password_s (AA== when empty, a
# 16-byte encrypted value when set) and in the log line
# Misultin.Host.ServerPassword (masked below).
umask 077
json_set "$SETTINGS/DedicatedSettings.JSON" \
  '.ServerName = $name | .ServerPassword = $pw | .MaxPlayerCount = $max' \
  --arg name "$NAME" --arg pw "$PASSWORD" --argjson max "$MAXPLAYERS"
umask 022

# Game mode: the rotation's first mission sets the A2S rule ModeName_s
# (StandardExfil, CombatOps, DestroyAA, VIP). Empty or "file" keeps the
# rotation file as it is. The mission files are the server's own defaults,
# recreated by the server if missing.
case "$(printf '%s' "${EXFIL_GAME_MODE:-}" | tr '[:upper:]' '[:lower:]')" in
  standard|standardexfil) MISSION="Standard Exfil.JSON" ;;
  combatops) MISSION="Combat Ops.JSON" ;;
  seekanddestroy|destroyaa) MISSION="Seek and Destroy.JSON" ;;
  vip) MISSION="VIP.JSON" ;;
  *) MISSION="" ;;
esac
if [ -n "$MISSION" ]; then
  jq -n --arg m "$MISSION" '{Missions: [$m], Version: 1}' > "$ROTATIONS/Mission Rotation.JSON"
fi

PORT="$(int_or "${EXFIL_PORT:-}" 7777 1 65535)"
QUERY_PORT="$(int_or "${EXFIL_QUERY_PORT:-}" 27015 1 65535)"
ARGS=(
  Exfil
  -log
  -Port="$PORT"
  -QueryPort="$QUERY_PORT"
  -apiport=127.0.0.1:3000
)

# stdout stops mid-boot (block-buffered on a pipe): send it to /dev/null and
# follow the log file the server writes as it goes. The server logs the join
# password in clear (Misultin.Host.ServerPassword = "..."): mask it by value
# and by pattern (a value under 3 characters is not masked by value).
start_tail() {
  (
    trap '' TERM INT
    tail -n +1 -F --pid="$1" "$LOG_FILE" 2>/dev/null \
      | /gameservers/_shared/mask-secrets EXFIL_SERVER_PASSWORD \
      | sed -u -E 's/(ServerPassword = ").*"/\1***"/; s/("ServerPassword" *: *").*"/\1***"/'
  ) &
}

STOPPING=""
SERVER_PID=""
on_stop() {
  STOPPING=1
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
}
trap on_stop TERM INT

export EXFIL_SERVER_PASSWORD
while :; do
  # The server renames the previous log to Exfil-backup-<date>.log at start;
  # move it away first so the tail never replays it, and keep a few.
  [ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$LOG_DIR/Exfil-prev-$(date +%Y.%m.%d-%H.%M.%S).log"
  ls -t "$LOG_DIR"/Exfil-prev-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f
  ls -t "$LOG_DIR"/Exfil-backup-*.log 2>/dev/null | tail -n +3 | xargs -r rm -f

  echo "Starting EXFIL Dedicated Server..."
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
    echo "EXFIL server stopped (exit $status)"
    exit 0
  fi
  # Should the server end by itself with status 0, start it again instead of
  # ending the container.
  if [ "$status" -eq 0 ]; then
    echo "EXFIL server exited by itself (exit 0): restarting"
    continue
  fi
  echo "EXFIL server exited with status $status" >&2
  exit "$status"
done
