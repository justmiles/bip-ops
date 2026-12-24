#!/bin/bash
set -e

# CryoFall dedicated server launch script.
# SteamCMD installs the server (app 1061710) in /game. It is a .NET 6 app, so the
# .NET 6 runtime is installed under /game/.dotnet on first start (kept on the
# /game volume, so the shared image does not grow for every other game).
# All state (settings, rates, saves, mods config) lives in /game/Data.
# Port: 6000/UDP (game, default)

cd /game

DOTNET_VERSION="6.0.36"
DOTNET_SHA512="afb6018fcabec468ccd7ae2f1131d8c9de7f4de7645b8f0c223efbbdbfdc515fb0642a399ebfe372c02044416c4cae463c9c802cd156b9da4181efff0e33ee94"
DOTNET_DIR=/game/.dotnet

if [ ! -x "$DOTNET_DIR/dotnet" ] || [ ! -d "$DOTNET_DIR/shared/Microsoft.NETCore.App/$DOTNET_VERSION" ]; then
  echo "Installing .NET runtime $DOTNET_VERSION..."
  TMP=$(mktemp -d)
  curl -fsSL -o "$TMP/dotnet.tar.gz" \
    "https://builds.dotnet.microsoft.com/dotnet/Runtime/${DOTNET_VERSION}/dotnet-runtime-${DOTNET_VERSION}-linux-x64.tar.gz"
  echo "$DOTNET_SHA512  $TMP/dotnet.tar.gz" | sha512sum -c -
  rm -rf "$DOTNET_DIR"
  mkdir -p "$DOTNET_DIR"
  tar -xzf "$TMP/dotnet.tar.gz" -C "$DOTNET_DIR"
  rm -rf "$TMP"
fi

export DOTNET_ROOT="$DOTNET_DIR"
export PATH="$DOTNET_DIR:$PATH"
export DOTNET_CLI_TELEMETRY_OPTOUT=1
export DOTNET_NOLOGO=1

DATA=/game/Data
SETTINGS="$DATA/SettingsServer.xml"
RATES="$DATA/ServerRates.config"
mkdir -p "$DATA"

# SettingsServer.xml holds GUIDs the server generates and text players edit in
# game, so it is never re-rendered. Seed it once, then rewrite only the tags
# BipOps manages.
if [ ! -f "$SETTINGS" ]; then
  cp /gameservers/cryofall/config/SettingsServer.default.xml "$SETTINGS"
fi

# set_setting <tag> <value>: replace <tag>...</tag>. The server parses some
# values (e.g. the name) as markup a second time, so even an escaped "&" crashes
# it at boot ("XmlException ... EntityName"). Drop "&", "<" and ">" instead.
set_setting() {
  TAG="$1" VALUE="$2" perl -0pi -e '
    my $v = $ENV{VALUE};
    $v =~ s/&/and/g; $v =~ tr/<>//d;
    s{<$ENV{TAG}>.*?</$ENV{TAG}>}{<$ENV{TAG}>$v</$ENV{TAG}>}s;
  ' "$SETTINGS"
}

set_setting name "${CRYOFALL_SERVER_NAME:-BipOps CryoFall Server}"
set_setting port "${CRYOFALL_PORT:-6000}"
set_setting is_public_server "${CRYOFALL_PUBLIC:-0}"
set_setting players_max_count "${CRYOFALL_MAX_PLAYERS:-50}"
set_setting no_client_mods "${CRYOFALL_NO_CLIENT_MODS:-0}"
set_setting autosave_interval "${CRYOFALL_AUTOSAVE_MINUTES:-15}"
# Optional: only touched when set, so in-game edits survive restarts.
[ -n "$CRYOFALL_OPERATORS" ] && set_setting server_operators_list "$CRYOFALL_OPERATORS"
[ -n "$CRYOFALL_MODERATORS" ] && set_setting server_moderators_list "$CRYOFALL_MODERATORS"
[ -n "$CRYOFALL_DESCRIPTION" ] && set_setting description "$CRYOFALL_DESCRIPTION"
[ -n "$CRYOFALL_WELCOME_MESSAGE" ] && set_setting welcome_message "$CRYOFALL_WELCOME_MESSAGE"

# ServerRates.config: "Key: value" lines; a leading "#" means "use default".
# The server writes the full commented file on start and keeps set values.
# set_rate <key> <value>: uncomment/replace the key, or append it.
set_rate() {
  touch "$RATES"
  if grep -qE "^#?$(printf '%s' "$1" | sed 's/\./\\./g'):" "$RATES"; then
    KEY="$1" VALUE="$2" perl -pi -e 's{^#?\Q$ENV{KEY}\E:.*$}{$ENV{KEY}: $ENV{VALUE}}' "$RATES"
  else
    printf '%s: %s\n' "$1" "$2" >>"$RATES"
  fi
}

[ -n "$CRYOFALL_PVP" ] && set_rate PvP "$CRYOFALL_PVP"
# CRYOFALL_RATES: extra rates as "Key=value;Key=value"
# (e.g. "LearningPointsGainMultiplier=2;CraftingSpeedMultiplier=2").
if [ -n "$CRYOFALL_RATES" ]; then
  IFS=';' read -ra PAIRS <<<"$CRYOFALL_RATES"
  for pair in "${PAIRS[@]}"; do
    key="${pair%%=*}"
    key="$(echo "$key" | xargs)"
    [ -z "$key" ] || [ "$key" == "$pair" ] && continue
    set_rate "$key" "$(echo "${pair#*=}" | xargs)"
  done
fi

# The server keeps a log file per start in Data/Logs (also printed to stdout).
# Drop old ones so they do not fill the volume or the backups.
find "$DATA/Logs" "$DATA/ChatLogs" -type f -mtime +"${CRYOFALL_LOG_RETENTION_DAYS:-7}" -delete 2>/dev/null || true

# The server reads console commands from stdin; keep it open on a FIFO so it
# never sees EOF (the console can then take e.g. "stop 0" if ever needed).
CONSOLE=/tmp/cryofall-console
rm -f "$CONSOLE"
mkfifo "$CONSOLE"
exec 3<>"$CONSOLE"

# On SIGTERM the .NET server logs "Received process exit call" and saves the
# world before it quits (verified with v1.33.1.15). bip-stop-game signals every
# bipops process; s6 may signal only this script, so forward it and wait.
SERVER_PID=""
stop_server() {
  echo "Stopping CryoFall server (it saves the world on SIGTERM)..."
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
  [ -n "$SERVER_PID" ] && wait "$SERVER_PID" || true
  exit 0
}
trap stop_server TERM INT

echo "Starting CryoFall Dedicated Server..."
cd /game/Binaries/Server
set -x
# loadOrNew loads Data/Saves or creates a new world when there is none.
dotnet CryoFall_Server.dll loadOrNew <&3 &
SERVER_PID=$!
set +x
wait "$SERVER_PID"
