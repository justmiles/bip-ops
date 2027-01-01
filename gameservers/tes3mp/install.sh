#!/bin/bash
set -e

# TES3MP installer for BipOps.
#
# TES3MP (multiplayer for The Elder Scrolls III: Morrowind, built on OpenMW) is not on Steam.
# The project publishes a Linux server package on its GitHub releases
# (https://github.com/TES3MP/TES3MP/releases); no account is needed. This runs at every
# container start (update-game) as bipops:
#
# - The release and the sha256 of the server package are pinned. GitHub lists no digest for
#   assets this old (2022), so the pin is the check.
# - The package holds the server binary, its Boost libraries, the CoreScripts (MIT) Lua server
#   scripts and their default data folder. LuaJIT comes from the image (libluajit-5.1-2).
#   The client-only parts (shaders, GUI layouts, the GUI font, the source archive) are left out.
#   No Morrowind file is part of it or needed by it.
# - The program goes to /game/tes3mp, replaced as a whole on an update. The world (the
#   scripts' data folder) lives in /game/tes3mp-data, which an update never touches.
# - The new build is unpacked next to the old one and swapped in only when the server binary,
#   its scripts and its libraries are there, so a failed download never breaks the existing
#   install. A file that fails the check is deleted.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

RELEASE=0.8.1
FILE=tes3mp-server-GNU+Linux-x86_64-release-0.8.1-68954091c5-6da3fdea59.tar.gz
# sha256 of the server package of tes3mp-0.8.1 (downloaded and checked 2026-12-31).
SHA256=106a56e32a00ff7a92b574fae0e25671e90a199f509b16d483a8d7da6fc3bcf0
URL="https://github.com/TES3MP/TES3MP/releases/download/tes3mp-$RELEASE/$FILE"

GAME=/game/tes3mp
DL=/game/.tes3mp-download
VERSION_FILE="$GAME/.bipops-version"

log() { echo "[tes3mp-install] $*"; }

installed_version() {
  [ -x "$GAME/tes3mp-server.x86_64" ] && [ -f "$GAME/server/scripts/serverCore.lua" ] &&
    [ -f "$VERSION_FILE" ] && tr -dc '0-9.' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed TES3MP $current."
    exit 0
  fi
  log "ERROR: $1 No TES3MP install to fall back to."
  exit 1
}

rm -rf /game/.tes3mp-install.* /game/.tes3mp-old.*
CURRENT=$(installed_version)
if [ "$CURRENT" == "$RELEASE" ]; then
  log "TES3MP $CURRENT is installed and current."
  exit 0
fi

log "Installing TES3MP $RELEASE (installed: ${CURRENT:-none})..."
mkdir -p "$DL"
PART="$DL/$FILE"
if ! curl -fsSL --max-time 900 --retry 3 --retry-delay 5 -o "$PART" "$URL"; then
  rm -f "$PART"
  keep_installed "Download of $URL failed."
fi
if [ "$(sha256sum "$PART" | cut -d' ' -f1)" != "$SHA256" ]; then
  rm -f "$PART"
  keep_installed "The download of $FILE did not match the pinned sha256 (deleted)."
fi
log "Checksum OK (sha256 ${SHA256:0:16}...)"

TMP="/game/.tes3mp-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT
if ! tar -xzf "$PART" -C "$TMP" --no-same-owner --no-same-permissions \
  --exclude='TES3MP-server/source.tar.gz' --exclude='TES3MP-server/_deps' \
  --exclude='TES3MP-server/server/.git' --exclude='TES3MP-server/resources/shaders' \
  --exclude='TES3MP-server/resources/mygui' --exclude='TES3MP-server/resources/vfs'; then
  keep_installed "Unpacking $FILE failed."
fi
NEW="$TMP/TES3MP-server"
if [ ! -f "$NEW/tes3mp-server.x86_64" ] || [ ! -f "$NEW/server/scripts/serverCore.lua" ] ||
  [ ! -f "$NEW/lib/libboost_system.so.1.67.0" ] || [ ! -f "$NEW/resources/version" ]; then
  keep_installed "$FILE has no TES3MP server, scripts or libraries."
fi
chmod 755 "$NEW/tes3mp-server.x86_64"
# Client-only files and the stock wrapper (it copies configs into \$HOME; start.sh runs the
# binary itself).
rm -f "$NEW/gamecontrollerdb.txt" "$NEW/defaults.bin" "$NEW/defaults-cs.bin" "$NEW/openmw.cfg" \
  "$NEW/openmw.cfg.install" "$NEW/tes3mp-client-default.cfg" "$NEW/tes3mp-prelaunch" "$NEW/tes3mp-server"
echo "$RELEASE" >"$NEW/.bipops-version"

# Swap in the checked build: two renames on one filesystem.
if [ -d "$GAME" ]; then
  mv "$GAME" "/game/.tes3mp-old.$$"
fi
mv "$NEW" "$GAME"
rm -rf "/game/.tes3mp-old.$$" "$DL"

log "TES3MP $RELEASE installed successfully ($(du -sm "$GAME" | cut -f1) MB)"
