#!/bin/bash
set -e

# 7 Days to Die Dedicated Server (server appid 294420) - native 64-bit Linux Unity
# build, anonymous SteamCMD download, fully headless (no Wine, no X display).
# https://7daystodie.fandom.com/wiki/Dedicated_Server
#
# The env var prefix is SDTD_ (not 7DAYSTODIE_) because shell identifiers cannot
# start with a digit.
#
# Settings live in /game/serverconfig.xml, rendered from config/serverconfig.xml by
# gomplate before this script runs. Saves and generated worlds live under
# /game/sdtd-data (UserDataFolder), which is what BipOps backs up.

cd /game

# The server loads Steamworks (server list + VAC) via steamclient.so. Point it at
# the copy SteamCMD already ships so Steamworks init succeeds on a headless host.
mkdir -p "$HOME/.steam/sdk64"
[ -f "$HOME/.steam/sdk64/steamclient.so" ] || \
  ln -s /usr/lib/steamcmd/linux64/steamclient.so "$HOME/.steam/sdk64/steamclient.so"

mkdir -p /game/sdtd-data

# The shipped startserver.sh does exactly this: native plugins sit next to the binary.
export LD_LIBRARY_PATH=".:${LD_LIBRARY_PATH}"

# Unity player flags: -batchmode -nographics for headless.
#
# -logfile cannot point at /dev/stdout: the process runs as the bipops user and Unity
# fails to reopen the root-owned stdout pipe ("Unable to open log file, exiting").
# Log to a real file and tail it to stdout so s6-log / svc-metrics (logregex) see it.
SDTD_LOG=/game/sdtd-data/server.log
: > "$SDTD_LOG"
tail -n +1 -F "$SDTD_LOG" &

START_OPTIONS=(
  -logfile "$SDTD_LOG"
  -quit
  -batchmode
  -nographics
  -dedicated
  -configfile=serverconfig.xml
  -UserDataFolder=/game/sdtd-data
)

# SDTD_CROSSPLATFORM=None runs the server Steam-only (no EOS login, no crossplay). It is
# the workaround for EOS outages where the server dies at startup with "Failed
# initializing cross platform user: AuthInvalidToken" (TokenGrant 401, Dec 2026). Pair it
# with SDTD_EAC_ENABLED=false. Launch args (not platform.cfg) so undoing it is just
# unsetting the var. The log then shows "Using server platform: Steam"; the
# "ignoring ... as config property" warnings for these args are harmless.
if [ "${SDTD_CROSSPLATFORM:-EOS}" = "None" ]; then
  START_OPTIONS+=(-crossplatform=None -serverplatforms=Steam,LAN)
fi

echo "Starting 7 Days to Die Dedicated Server..."
set -x
exec ./7DaysToDieServer.x86_64 "${START_OPTIONS[@]}"
