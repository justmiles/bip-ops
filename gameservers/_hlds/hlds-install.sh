#!/bin/bash
set -e

# Shared installer for Half-Life Dedicated Server (HLDS, Steam app 90) games.
# Usage: hlds-install.sh <mod folder>   e.g. cstrike, czero, valve, gearbox, tfc, dod
#
# Runs as the bipops user from update-game (the game's .bip-ops.yaml has steamid: 0
# so update-game calls the game's install.sh, which execs this script).
#
# App 90 is one app for every GoldSrc mod; the mod is picked with
# "+app_set_config 90 mod <mod>". Its downloads are known to end incomplete
# (missing mod folder or a manifest without SharedDepots). Every install is
# checked for the engine, the valve and mod folders, the mod's game library and
# its maps, and retried with validate. update-game ignores an install.sh exit
# status (its output pipes into s6-log), so hlds-start.sh repeats the check and
# refuses to start a half install.
#
# Env:
#   HLDS_INSTALL_ATTEMPTS  install attempts before giving up (default 3)
#   HLDS_BETA              optional Steam beta branch of app 90 (e.g. steam_legacy)

MOD="${1:?usage: hlds-install.sh <mod folder>}"
STEAMCMD=/usr/lib/steamcmd/steamcmd.sh
# shellcheck source=hlds-lib.sh
. /gameservers/_hlds/hlds-lib.sh
APP=$HLDS_APP
MANIFEST=$HLDS_MANIFEST
ATTEMPTS="${HLDS_INSTALL_ATTEMPTS:-3}"

cd /game

installed_build() {
  sed -n -E 's/^[[:space:]]+"buildid"[[:space:]]+"([0-9]+)".*/\1/p' "$MANIFEST" 2>/dev/null | head -n1
}

latest_build() {
  local branch="${HLDS_BETA:-public}"
  "$STEAMCMD" +login anonymous +app_info_print "$APP" +quit 2>/dev/null |
    grep -EA 1000 '^\s+"branches"' |
    grep -EA 5 "^\s+\"${branch}\"" |
    grep -m 1 -E '^\s+"buildid"' |
    awk '{print $2}' | tr -d '"'
}

steam_install() {
  local update=("$APP")
  [ -n "$HLDS_BETA" ] && update+=(-beta "$HLDS_BETA")
  update+=(validate)
  "$STEAMCMD" +force_install_dir /game +login anonymous \
    +app_set_config "$APP" mod "$MOD" \
    +app_update "${update[@]}" +quit || echo "SteamCMD exited with $?"
}

if [ -z "$(hlds_install_problem)" ]; then
  CURRENT=$(installed_build)
  LATEST=$(latest_build || true)
  if [ -n "$LATEST" ] && [ "$CURRENT" == "$LATEST" ]; then
    echo "HLDS ($MOD) is up to date. Current build: $CURRENT"
    exit 0
  fi
  echo "HLDS ($MOD) update: ${CURRENT:-unknown} -> ${LATEST:-unknown}"
fi

for attempt in $(seq 1 "$ATTEMPTS"); do
  echo "Installing HLDS app $APP mod $MOD (attempt $attempt/$ATTEMPTS)..."
  steam_install
  problem=$(hlds_install_problem)
  if [ -z "$problem" ]; then
    echo "HLDS ($MOD) build $(installed_build) installed and complete"
    exit 0
  fi
  echo "HLDS install incomplete: $problem"
  # A manifest without SharedDepots makes SteamCMD think the app is done; drop it
  # so the next attempt downloads and validates everything again.
  rm -f "$MANIFEST"
done

echo "ERROR: HLDS ($MOD) install still incomplete after $ATTEMPTS attempts: $problem"
exit 1
