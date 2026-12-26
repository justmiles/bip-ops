#!/bin/bash
set -e

# Left 4 Dead Dedicated Server (SRCDS)
# Native 32-bit Linux build, anonymous SteamCMD download (appid 222840, ~8.5 GB),
# fully headless. Game folder "left4dead"; The Sacrifice ships in left4dead_dlc3.

cd /game

# update-game ignores install.sh's exit status: refuse to start a half install.
SRCDS_APP=222840
SRCDS_GAMEDIR=left4dead
. /gameservers/left4dead/l4d-required.sh
SRCDS_REQUIRED="$L4D_REQUIRED"
. /gameservers/_srcds/srcds-lib.sh
PROBLEM=$(srcds_install_problem)
if [ -n "$PROBLEM" ]; then
  echo "ERROR: Left 4 Dead install is incomplete ($PROBLEM). Not starting; see the update log above."
  exit 1
fi

# A crash must not dump a core on the Nomad host (core_pattern pipes to systemd-coredump).
ulimit -c 0

# The 32-bit server loads Steamworks from ~/.steam/sdk32/steamclient.so; use SteamCMD's copy.
mkdir -p "$HOME/.steam/sdk32"
ln -sfn /usr/lib/steamcmd/linux32/steamclient.so "$HOME/.steam/sdk32/steamclient.so"

# Settings and custom campaigns live in one backed-up folder. The game reads
# them through symlinks: cfg/server.cfg, cfg/custom.cfg and the addons folder.
DATA=/game/left4dead_bipops
mkdir -p "$DATA/addons"
[ -f "$DATA/custom.cfg" ] || printf '// Your own server commands. Runs after the BipOps settings.\n' >"$DATA/custom.cfg"
ln -sfn "$DATA/server.cfg" /game/left4dead/cfg/server.cfg
ln -sfn "$DATA/custom.cfg" /game/left4dead/cfg/custom.cfg
if [ -d /game/left4dead/addons ] && [ ! -L /game/left4dead/addons ]; then
  # First start: keep anything already there (the stock readme), then link.
  cp -an /game/left4dead/addons/. "$DATA/addons/" 2>/dev/null || true
  rm -rf /game/left4dead/addons
fi
ln -sfn "$DATA/addons" /game/left4dead/addons

# A .vpk without the VPK signature makes the server exit 0 right after
# "Console initialized." with no error. Move such files aside so a broken
# upload cannot keep the server down.
for f in "$DATA"/addons/*.vpk; do
  [ -f "$f" ] || continue
  if [ "$(od -An -tx1 -N4 "$f" | tr -d ' \n')" != "3412aa55" ]; then
    mkdir -p "$DATA/addons-rejected"
    mv -f "$f" "$DATA/addons-rejected/"
    echo "WARNING: $(basename "$f") is not a valid VPK; moved to left4dead_bipops/addons-rejected"
  fi
done

MODE=$(echo "${L4D_GAMEMODE:-coop}" | tr '[:upper:]' '[:lower:]')
case "$MODE" in
  coop|versus|survival) ;;
  *) echo "Unknown game mode '$MODE'; using coop"; MODE=coop ;;
esac

# First map of a campaign for a mode, read from the game's own mission file.
first_map() {
  local f
  for f in /game/left4dead/missions/"$1".txt /game/left4dead_dlc3/missions/"$1".txt; do
    [ -f "$f" ] || continue
    awk -v mode="\"$2\"" '
      { sub(/\r$/, "") }  # the mission files have CRLF line endings
      $1 == mode && NF == 1 { found = 1; next }
      found && $1 == "\"Map\"" { gsub(/"/, "", $2); print $2; exit }
    ' "$f"
    return
  done
}

CAMPAIGN=$(echo "${L4D_CAMPAIGN:-hospital}" | tr '[:upper:]' '[:lower:]')
MAP=$(first_map "$CAMPAIGN" "$MODE")
if [ -z "$MAP" ]; then
  echo "Campaign '$CAMPAIGN' has no $MODE map; using No Mercy (hospital)"
  MAP=$(first_map hospital "$MODE")
fi
if [ -z "$MAP" ]; then
  echo "ERROR: no start map found for mode $MODE in the mission files. Not starting."
  exit 1
fi
echo "Game mode $MODE, campaign $CAMPAIGN, starting map $MAP"

PORT="${L4D_PORT:-27015}"
# Game + Steam A2S query share the UDP -port; RCON is TCP on the same number.
# Passwords stay in server.cfg, never on the command line. Mode is set before
# the map loads; server.cfg runs during map load. -norestart: s6 and bip-ops
# handle restarts, srcds_run must not relaunch a crashed server by itself.
START_OPTIONS=(
  -game left4dead
  -console
  -norestart
  -strictportbind
  -port "$PORT"
  -maxplayers 8
  +mp_gamemode "$MODE"
  +map "$MAP"
)

echo "Starting Left 4 Dead Dedicated Server..."
exec /gameservers/_shared/run-masked.sh L4D_RCON_PASSWORD L4D_PASSWORD -- ./srcds_run "${START_OPTIONS[@]}"
