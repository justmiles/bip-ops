#!/bin/bash
set -e

# Longvinter dedicated server (native Linux UE5, Steam app 1639880).
# Ports:
#   LONGVINTER_PORT  UDP game port (default 7777). The only socket the server
#                    opens: the query port of older guides (27015/27016) is
#                    never bound, and the server lists itself through Epic
#                    Online Services.
#
# Settings live in Saved/Config/LinuxServer/Game.ini under -UserDir; start.sh
# writes the whole file at every start from the LONGVINTER_* variables.

INSTALL=/game
BIN="$INSTALL/Longvinter/Binaries/Linux/LongvinterServer-Linux-Shipping"
if [ ! -x "$BIN" ]; then
  echo "Longvinter server binary missing: the install is incomplete" >&2
  exit 1
fi

# The depot ships its own Longvinter/Saved folder (a 2022 log and stale
# SaveGames/*.sav files), and SteamCMD's validate at every start would put
# those files back over a live world kept there. -UserDir moves everything the
# server writes (config, saves, logs, EOS cache) to /game/longvinter instead.
USERDIR=/game/longvinter
CONF_DIR="$USERDIR/Saved/Config/LinuxServer"
LOG_DIR="$USERDIR/Saved/Logs"
LOG_FILE="$LOG_DIR/Longvinter.log"
mkdir -p "$CONF_DIR" "$LOG_DIR" "$USERDIR/Saved/SaveGames"

# The install's Engine.ini carries the game's Epic Online Services client id
# and secret (the developer ships them; no account or key of our own). Copy it
# at every start so an update that changes them is picked up.
cp -f "$INSTALL/Longvinter/Saved/Config/LinuxServer/Engine.ini" "$CONF_DIR/Engine.ini"

# A crash would otherwise pipe a core dump to the Nomad host.
ulimit -c 0

# --- settings ---------------------------------------------------------------
one_line() { printf '%s' "$1" | tr -d '\r\n'; }
int_or() { # value default min max
  local v="$1"
  if [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge "$3" ] && [ "$v" -le "$4" ]; then echo "$v"; else echo "$2"; fi
}
bool_or() { # value default
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    true|1|yes) echo true ;;
    false|0|no) echo false ;;
    *) echo "$2" ;;
  esac
}

NAME="$(one_line "${LONGVINTER_SERVER_NAME:-BipOps Longvinter Server}")"
[ -n "$NAME" ] || NAME="BipOps Longvinter Server"
MOTD="$(one_line "${LONGVINTER_MOTD:-Welcome to Longvinter Island!}")"
WEBSITE="$(one_line "${LONGVINTER_WEBSITE:-}")"
TAG="$(one_line "${LONGVINTER_TAG:-none}")"
[ -n "$TAG" ] || TAG=none
MAXPLAYERS="$(int_or "${LONGVINTER_MAX_PLAYERS:-}" 32 1 100)"
MAXTENTS="$(int_or "${LONGVINTER_MAX_TENTS:-}" 3 1 50)"
# Autosave interval: minutes in the catalog, seconds for the game
# (SavingInterval; the game's default is 300). A stop does not save (SIGTERM
# and SIGINT exit at once, and there is no console to ask for a save), so this
# is the most a stop can lose.
SAVE_MIN="$(int_or "${LONGVINTER_SAVE_MINUTES:-}" 2 1 30)"
PVP="$(bool_or "${LONGVINTER_PVP:-}" true)"
TENTDECAY="$(bool_or "${LONGVINTER_TENT_DECAY:-}" true)"

# The game accepts letters and digits only in the join password. Refuse any
# other value instead of changing it behind the owner's back (never print it).
PASSWORD="${LONGVINTER_PASSWORD:-}"
if [ -n "$PASSWORD" ] && ! [[ "$PASSWORD" =~ ^[A-Za-z0-9]+$ ]]; then
  echo "LONGVINTER_PASSWORD may contain only letters and digits (A-Z, a-z, 0-9): fix the join password in the server settings." >&2
  exit 1
fi

# Admins are EOS product user ids (32 hex characters, shown in game under
# Options > General). Accept spaces or commas between them; drop anything else.
ADMINS=""
for id in $(printf '%s' "${LONGVINTER_ADMIN_IDS:-}" | tr ',;' '  '); do
  id="$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]')"
  if [[ "$id" =~ ^[0-9a-f]{32}$ ]]; then
    ADMINS="${ADMINS:+$ADMINS }$id"
  else
    echo "Ignoring admin id '$id': an EOS id is 32 characters, 0-9 and a-f." >&2
  fi
done

# RestartTime24h: the server's own daily restart hour (the stock file says 6).
# Off (-1): a BipOps server should not bounce once a day. Should the server
# still exit by itself with status 0, the loop below starts it again.
RESTART_HOUR=-1

umask 077
cat > "$CONF_DIR/Game.ini" <<EOF
[/game/blueprints/server/gi_advancedsessions.gi_advancedsessions_c]
ServerName=$NAME
ServerMOTD=$MOTD
CommunityWebsite=$WEBSITE
MaxPlayers=$MAXPLAYERS
Password=$PASSWORD
CoopPlay=false
CoopSpawn=0
CheckVPN=false
ServerTag=$TAG
DisableWanderingTraders=false

[/game/blueprints/server/gm_longvinter.gm_longvinter_c]
AdminSteamID=$ADMINS
DefaultPrestigeLevel=1
ChestRespawnTime=900
MaxTents=$MAXTENTS
PVP=$PVP
RestartTime24h=$RESTART_HOUR
SaveBackups=false
TentDecay=$TENTDECAY
Hardcore=false
PriceFluctuationMultiplier=1
MoneyDropMultiplier=0
WeaponDamageMultiplier=1
EnergyDrainMultiplier=1
SavingInterval=$(( SAVE_MIN * 60 ))
EOF
umask 022

PORT="$(int_or "${LONGVINTER_PORT:-}" 7777 1 65535)"
ARGS=(Longvinter -Port="$PORT" -UserDir="$USERDIR" -log)

# The server writes its log file as it goes; follow that (through a filter)
# instead of stdout. The filter drops libcurl's per-request debug dump
# (~30 "libcurl info message cache" lines for every call the game makes to
# its own web API) and masks the join password should it ever show up.
start_tail() {
  (trap '' TERM INT; exec tail -n +1 -F --pid="$1" "$LOG_FILE" 2>/dev/null) \
    | (trap '' TERM INT; exec grep --line-buffered -v 'LogHttp: Warning: 0x[0-9a-f]*: libcurl info message cache') \
    | /gameservers/_shared/mask-secrets LONGVINTER_PASSWORD &
}

STOPPING=""
SERVER_PID=""
# A container stop (bip-stop-game) TERMs the server directly; it then exits by
# itself in about 3 s. Do not forward a second signal: only wait.
trap 'STOPPING=1' TERM INT

while :; do
  # The server renames the previous log at start; move it away first so the
  # tail never replays it, and keep the last 5.
  [ -f "$LOG_FILE" ] && mv -f "$LOG_FILE" "$LOG_DIR/Longvinter-prev-$(date +%Y.%m.%d-%H.%M.%S).log"
  ls -t "$LOG_DIR"/Longvinter-prev-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f
  ls -t "$LOG_DIR"/Longvinter-backup-*.log 2>/dev/null | tail -n +3 | xargs -r rm -f
  ls -t "$LOG_DIR"/AdminPanelServer-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f

  echo "Starting Longvinter Dedicated Server..."
  echo "+ $BIN ${ARGS[*]}"
  cd "$INSTALL"
  "$BIN" "${ARGS[@]}" >/dev/null 2>&1 &
  SERVER_PID=$!
  # Wait for the log file of this run before following it.
  for _ in $(seq 1 100); do [ -f "$LOG_FILE" ] && break; sleep 0.1; done
  start_tail "$SERVER_PID"

  status=0
  wait "$SERVER_PID" || status=$?
  # A trapped signal interrupts the first wait; wait again for the real exit.
  while kill -0 "$SERVER_PID" 2>/dev/null; do wait "$SERVER_PID" || status=$?; done
  sleep 1
  if [ -n "$STOPPING" ]; then
    echo "Longvinter server stopped (exit $status)"
    exit 0
  fi
  # The server quits by itself for its daily restart (RestartTime24h): start
  # it again instead of ending the container. Any other exit is a failure.
  if [ "$status" -eq 0 ]; then
    echo "Longvinter server exited by itself (exit 0): restarting"
    continue
  fi
  echo "Longvinter server exited with status $status" >&2
  exit "$status"
done
