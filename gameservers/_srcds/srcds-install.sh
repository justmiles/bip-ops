#!/bin/bash
set -e

# Shared installer for Source dedicated servers that need an install check.
# Usage: srcds-install.sh <steam app id> <game folder> [required file...]
#   e.g. srcds-install.sh 222840 left4dead left4dead/maps/l4d_hospital01_apartment.bsp
#
# Runs as the bipops user from update-game (the game's .bip-ops.yaml has
# steamid: 0, so update-game calls the game's install.sh, which execs this).
#
# Left 4 Dead 2 (222860) was reported to fail anonymous Linux installs with
# "Invalid platform". The known workaround: in one anonymous session, force the
# platform to windows and install, then force it back to linux and install again
# with validate. A plain Linux install is tried first; the workaround runs only
# when the install is still incomplete. Every attempt is checked (Linux launcher,
# engine and game libraries, maps, required files, manifest). update-game ignores
# an install.sh exit status, so start.sh must repeat srcds_install_problem.
#
# Env:
#   SRCDS_INSTALL_ATTEMPTS  plain Linux attempts before the workaround (default 2)
#   SRCDS_BETA              optional Steam beta branch

SRCDS_APP="${1:?usage: srcds-install.sh <appid> <game folder> [required file...]}"
SRCDS_GAMEDIR="${2:?usage: srcds-install.sh <appid> <game folder> [required file...]}"
shift 2
SRCDS_REQUIRED="$*"
STEAMCMD=/usr/lib/steamcmd/steamcmd.sh
# shellcheck source=srcds-lib.sh
. /gameservers/_srcds/srcds-lib.sh
ATTEMPTS="${SRCDS_INSTALL_ATTEMPTS:-2}"

cd /game

installed_build() {
  sed -n -E 's/^[[:space:]]+"buildid"[[:space:]]+"([0-9]+)".*/\1/p' "$SRCDS_MANIFEST" 2>/dev/null | head -n1
}

latest_build() {
  local branch="${SRCDS_BETA:-public}"
  "$STEAMCMD" +login anonymous +app_info_print "$SRCDS_APP" +quit 2>/dev/null |
    grep -EA 1000 '^\s+"branches"' |
    grep -EA 5 "^\s+\"${branch}\"" |
    grep -m 1 -E '^\s+"buildid"' |
    awk '{print $2}' | tr -d '"'
}

update_args() {
  local args=(+app_update "$SRCDS_APP")
  [ -n "$SRCDS_BETA" ] && args+=(-beta "$SRCDS_BETA")
  args+=(validate)
  printf '%s\n' "${args[@]}"
}

plain_install() {
  mapfile -t upd < <(update_args)
  "$STEAMCMD" +@sSteamCmdForcePlatformType linux +force_install_dir /game \
    +login anonymous "${upd[@]}" +quit || echo "SteamCMD exited with $?"
}

# Windows first, then Linux with validate, in one anonymous session.
platform_flip_install() {
  mapfile -t upd < <(update_args)
  "$STEAMCMD" +force_install_dir /game +login anonymous \
    +@sSteamCmdForcePlatformType windows "${upd[@]}" \
    +@sSteamCmdForcePlatformType linux "${upd[@]}" +quit || echo "SteamCMD exited with $?"
}

if [ -z "$(srcds_install_problem)" ]; then
  CURRENT=$(installed_build)
  LATEST=$(latest_build || true)
  if [ -n "$LATEST" ] && [ "$CURRENT" == "$LATEST" ]; then
    echo "App $SRCDS_APP is up to date. Current build: $CURRENT"
    exit 0
  fi
  echo "App $SRCDS_APP update: ${CURRENT:-unknown} -> ${LATEST:-unknown}"
fi

problem=""
for attempt in $(seq 1 "$ATTEMPTS") workaround; do
  if [ "$attempt" = workaround ]; then
    echo "Installing app $SRCDS_APP with the windows-then-linux platform workaround..."
    platform_flip_install
  else
    echo "Installing app $SRCDS_APP for Linux (attempt $attempt/$ATTEMPTS)..."
    plain_install
  fi
  problem=$(srcds_install_problem)
  if [ -z "$problem" ]; then
    echo "App $SRCDS_APP build $(installed_build) installed and complete"
    exit 0
  fi
  echo "App $SRCDS_APP install incomplete: $problem"
  # Drop the manifest so the next attempt downloads and validates everything again.
  rm -f "$SRCDS_MANIFEST"
done

echo "ERROR: app $SRCDS_APP install still incomplete after $ATTEMPTS attempts and the platform workaround: $problem"
exit 1
