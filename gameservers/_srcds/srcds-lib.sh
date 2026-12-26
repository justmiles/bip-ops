# shellcheck shell=bash
# Shared Source dedicated server (SRCDS) install helpers, sourced by
# srcds-install.sh and by a game's start.sh. Needs SRCDS_APP and SRCDS_GAMEDIR;
# SRCDS_REQUIRED may list more files (relative to /game) that must exist.
SRCDS_MANIFEST=/game/steamapps/appmanifest_${SRCDS_APP}.acf

# Prints the first problem with the install, or nothing when it is complete:
# the Linux launcher, engine and game libraries (32-bit ELF), maps, any extra
# required files, and an app manifest SteamCMD marked fully installed.
srcds_install_problem() {
  local f maps
  for f in srcds_run srcds_linux bin/engine.so bin/dedicated.so "$SRCDS_GAMEDIR/bin/server.so" $SRCDS_REQUIRED; do
    [ -s "/game/$f" ] || { echo "missing /game/$f"; return; }
  done
  # A Windows-only download (the "Invalid platform" failure mode) has no ELF files.
  [ "$(od -An -c -N4 /game/srcds_linux | tr -d ' ')" = '177ELF' ] || { echo "/game/srcds_linux is not a Linux binary"; return; }
  maps=$(find "/game/$SRCDS_GAMEDIR/maps" -maxdepth 1 -name '*.bsp' 2>/dev/null | wc -l)
  [ "$maps" -gt 0 ] || { echo "no maps in /game/$SRCDS_GAMEDIR/maps"; return; }
  [ -f "$SRCDS_MANIFEST" ] || { echo "missing $SRCDS_MANIFEST"; return; }
  grep -Eq '"StateFlags"[[:space:]]+"4"' "$SRCDS_MANIFEST" || { echo "$SRCDS_MANIFEST is not marked fully installed"; return; }
}
