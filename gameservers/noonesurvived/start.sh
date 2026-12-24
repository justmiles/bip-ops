#!/bin/bash
set -e

# No One Survived dedicated server (Windows only, Unreal Engine 5, run under distro Wine).
# Steam app 2329680 (anonymous SteamCMD, Windows platform); the game is app 1963370.
#   7777/udp  - game port (NOONESURVIVED_PORT), Unreal IpNetDriver
#   27015/udp - Steam query port (NOONESURVIVED_QUERY_PORT); A2S answers here
# Both are advertised to Steam, so publish them with the same external and internal numbers.
# Needs no display, vcrun2022 or corefonts (the Pelican egg installs both; not needed).

cd /game
ulimit -c 0

export WINEPREFIX=/game/.wine
export WINEARCH=win64
export WINEDEBUG=-all
export SteamAppId=1963370
unset DISPLAY

PORT="${NOONESURVIVED_PORT:-7777}"
QUERY_PORT="${NOONESURVIVED_QUERY_PORT:-27015}"
SERVER_NAME="${NOONESURVIVED_SERVER_NAME:-BipOps No One Survived Server}"
SAVE_NAME="${NOONESURVIVED_SAVE_NAME:-BipOps}"
MAX_PLAYERS="${NOONESURVIVED_MAX_PLAYERS:-8}"
ZOMBIES="${NOONESURVIVED_ZOMBIE_SPAWN:-50}"
REGION="${NOONESURVIVED_REGION:-All}"
PASSWORD="${NOONESURVIVED_PASSWORD:-}"
ADMIN_PASSWORD="${NOONESURVIVED_ADMIN_PASSWORD:-}"
PVP="${NOONESURVIVED_PVP:-False}"
DAY_LENGTH="${NOONESURVIVED_DAY_LENGTH:-45}"
ZOMBIE_ATTACK="${NOONESURVIVED_ZOMBIE_ATTACK:-True}"
ZOMBIE_ATTACK_DAY="${NOONESURVIVED_ZOMBIE_ATTACK_DAY:-7}"

# Normalize True/False the way the game writes them.
bool() {
  case "${1,,}" in
    true|1|yes|on) echo True ;;
    *) echo False ;;
  esac
}
# INI values: one line, no quotes, comment or escape characters.
clean() { printf '%s' "$1" | tr -d '\r\n"\;#'; }

if ! [[ "$MAX_PLAYERS" =~ ^[0-9]+$ ]] || [ "$MAX_PLAYERS" -lt 1 ] || [ "$MAX_PLAYERS" -gt 50 ]; then
  echo "NOONESURVIVED_MAX_PLAYERS must be 1-50 (got '$MAX_PLAYERS'), using 8"
  MAX_PLAYERS=8
fi
if ! [[ "$ZOMBIES" =~ ^[0-9]+$ ]] || [ "$ZOMBIES" -lt 25 ] || [ "$ZOMBIES" -gt 100 ]; then
  echo "NOONESURVIVED_ZOMBIE_SPAWN must be 25-100 (got '$ZOMBIES'), using 50"
  ZOMBIES=50
fi
case "$REGION" in
  All|AF|AS|EU|NA|OC|SA) ;;
  *) echo "NOONESURVIVED_REGION must be All, AF, AS, EU, NA, OC or SA (got '$REGION'), using All"; REGION=All ;;
esac
# The save files are <SaveName>_<n>.sav, so the name must not contain an underscore.
if ! [[ "$SAVE_NAME" =~ ^[A-Za-z0-9-]{1,32}$ ]]; then
  echo "NOONESURVIVED_SAVE_NAME may only use letters, digits and '-' (got '$SAVE_NAME'), using BipOps"
  SAVE_NAME=BipOps
fi
case "$DAY_LENGTH" in
  45|90|120) ;;
  *) echo "NOONESURVIVED_DAY_LENGTH must be 45, 90 or 120 (got '$DAY_LENGTH'), using 45"; DAY_LENGTH=45 ;;
esac
if ! [[ "$ZOMBIE_ATTACK_DAY" =~ ^[0-9]+$ ]] || [ "$ZOMBIE_ATTACK_DAY" -lt 1 ] || [ "$ZOMBIE_ATTACK_DAY" -gt 30 ]; then
  echo "NOONESURVIVED_ZOMBIE_ATTACK_DAY must be 1-30 (got '$ZOMBIE_ATTACK_DAY'), using 7"
  ZOMBIE_ATTACK_DAY=7
fi
SERVER_NAME="$(clean "$SERVER_NAME")"
PASSWORD="$(clean "$PASSWORD")"
ADMIN_PASSWORD="$(clean "$ADMIN_PASSWORD")"
# The password only works with NeedPassword=True.
NEED_PASSWORD=False
[ -n "$PASSWORD" ] && NEED_PASSWORD=True

SAVED=/game/WRSH/Saved
CONFIG_DIR="$SAVED/Config/WindowsServer"
LOG_DIR="$SAVED/Logs"
LOG_FILE="$LOG_DIR/WRSH.log"
BIN=/game/WRSH/Binaries/Win64/WRSHServer.exe
mkdir -p "$CONFIG_DIR" "$SAVED/SaveGames" "$LOG_DIR"

# ini_merge <file> <section> KEY=VALUE...: set the keys in one section, keep every other line.
# The game writes its own keys to Game.ini, so the files are edited in place, never re-rendered.
# Values travel through the environment so awk does not interpret escapes.
ini_merge() {
  local file="$1" section="$2" tmp
  shift 2
  [ -f "$file" ] || : > "$file"
  tmp="$(mktemp "$(dirname "$file")/.ini.XXXXXX")"
  SECTION="[$section]" PAIRS="$(printf '%s\n' "$@")" awk '
    BEGIN {
      n = split(ENVIRON["PAIRS"], lines, "\n")
      for (i = 1; i <= n; i++) {
        if (lines[i] == "") continue
        k = lines[i]; sub(/=.*/, "", k)
        v = lines[i]; sub(/^[^=]*=/, "", v)
        want[k] = v; order[++nk] = k
      }
    }
    function flush(   i) {
      for (i = 1; i <= nk; i++) if (!(order[i] in done)) print order[i] "=" want[order[i]]
      flushed = 1
    }
    { sub(/\r$/, "") }
    $0 == ENVIRON["SECTION"] { insec = 1; seen = 1; print; next }
    /^\[/ { if (insec && !flushed) flush(); insec = 0; print; next }
    insec {
      k = $0; sub(/=.*/, "", k)
      if (k in want) { if (!(k in done)) { print k "=" want[k]; done[k] = 1 }; next }
      if ($0 == "" && !flushed) flush()
    }
    { print }
    END {
      if (!seen) { print ""; print ENVIRON["SECTION"] }
      if (!flushed) flush()
    }
  ' "$file" > "$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$file"
}

GAME_INI="$CONFIG_DIR/Game.ini"
ENGINE_INI="$CONFIG_DIR/Engine.ini"
ini_merge "$GAME_INI" ServerSetting \
  "SaveName=$SAVE_NAME" \
  "ServerName=$SERVER_NAME" \
  "NeedPassword=$NEED_PASSWORD" \
  "Password=$PASSWORD" \
  "MaxPlayers=$MAX_PLAYERS" \
  "NumOfZombieSpawn=$ZOMBIES" \
  "Region=$REGION" \
  "AdminPassword=$ADMIN_PASSWORD" \
  "AutoUpdate=False"
ini_merge "$GAME_INI" GameSettings \
  "PVP=$(bool "$PVP")" \
  "DayLength=$DAY_LENGTH" \
  "ZombieAttack=$(bool "$ZOMBIE_ATTACK")" \
  "ZombieAttackDay=$ZOMBIE_ATTACK_DAY"
# Steam networking must stay off: the server does not start with it on (Pelican egg).
ini_merge "$ENGINE_INI" URL "Port=$PORT"
ini_merge "$ENGINE_INI" OnlineSubsystemSteam \
  "bUseSteamNetworking=False" \
  "GameServerQueryPort=$QUERY_PORT"
# The shipped Engine.ini turns logging off ([Core.Log] global = none), which hides the ready line,
# joins and errors. Drop that section; the log filter below removes the noise instead.
sed -i '/^\[Core\.Log\]/,/^\[/{/^\[Core\.Log\]/d;/^\[/!d}' "$ENGINE_INI"

# Create the Wine prefix once (cheap on restarts).
if [ ! -f "$WINEPREFIX/system.reg" ]; then
  echo "Creating Wine prefix in $WINEPREFIX..."
  wineboot --init >/dev/null 2>&1 || true
  wineserver -w || true
fi

ARGS=(-server -log -Port="$PORT" -QueryPort="$QUERY_PORT")
# shellcheck disable=SC2206
ARGS+=(${NOONESURVIVED_EXTRA_ARGS:-})

# Follow the -log file (stdout under Wine is block-buffered). Start from an empty file; keep only
# the newest rotated logs.
rm -f "$LOG_FILE"
# shellcheck disable=SC2012
ls -t "$LOG_DIR"/WRSH-backup-*.log 2>/dev/null | tail -n +6 | xargs -r rm -f

echo "Starting No One Survived server: port=$PORT query=$QUERY_PORT max_players=$MAX_PLAYERS save=$SAVE_NAME region=$REGION password=$NEED_PASSWORD"
wine "$BIN" "${ARGS[@]}" >/dev/null 2>&1 &
SERVER_PID=$!

# Boot logs about 13,000 lines of Blueprint script warnings (LogScript plus indented call stacks,
# mostly BP_VehicleBase) and verbose Steam sockets chatter. Drop those, and mask anything that
# looks like a password should the game ever log one.
tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null \
  | awk -W interactive '
      { sub(/\r$/, "") }
      /^[ \t]/ { if (skip) next }
      /^$/ { next }
      { skip = 0 }
      /LogScript: |LogSteamSocketsAPI: Verbose|^This is usually a symptom/ { skip = 1; next }
      { gsub(/Password=[^ ]+/, "Password=***"); print; fflush() }
    ' &

# The server does not save on SIGTERM or SIGINT under Wine (it exits within a second, nothing
# logged) and has no console or RCON to ask for a save. See the README for the loss window.
trap 'kill -TERM "$SERVER_PID" 2>/dev/null || true' TERM INT
status=0
wait "$SERVER_PID" || status=$?
if kill -0 "$SERVER_PID" 2>/dev/null; then wait "$SERVER_PID" || status=$?; fi
sleep 1
exit "$status"
