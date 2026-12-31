#!/bin/bash
set -e

# Xonotic installer for BipOps.
#
# Xonotic is not on Steam. Team Xonotic publishes one release zip (client and server for every
# system, ~1.24 GB) on its own site, https://dl.xonotic.org/, with a sha512 list next to it
# (https://dl.xonotic.org/xonotic-<version>.sha512). No account is needed. This runs at every
# container start (update-game) as bipops:
#
# - The version is pinned (releases are rare and there is no machine-readable "latest" index;
#   the download page only lists files). The sha512 is pinned per known version too, and the
#   site's own .sha512 list must agree with it when it can be read.
# - Nothing is downloaded when the pinned version is already installed.
# - The zip goes to /game/.xonotic-download and a cut download is resumed at the next start
#   (curl -C -); a zip that fails the checksum is deleted. The zip is deleted once unpacked.
# - Only what the Linux dedicated server needs is unpacked (~1.07 GB): the server binary, the
#   game, map and compatibility data, the fonts, the master server key and the licence files.
#   The client binaries, the music pack, the sources and the Windows/macOS files are left out.
# - The new build is unpacked next to the old one and only swapped in when the server binary
#   and the data are there, so a failed or partial download never breaks the existing install.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

VERSION=0.8.6
# sha512 of xonotic-0.8.6.zip, from https://dl.xonotic.org/xonotic-0.8.6.sha512 (checked
# 2026-12-31 against a full download).
SHA512=cb39879e96f19abb2877588c2d50c5d3e64dd68153bec3dd1bebedf4d765e506afa419c28381d7005aed664cb1a042571c132b5b319e4308cab67745d996c2a6
SITE=https://dl.xonotic.org
ZIP="xonotic-$VERSION.zip"

GAME=/game/xonotic
DL=/game/.xonotic-download
VERSION_FILE="$GAME/.bipops-version"

log() { echo "[xonotic-install] $*"; }

installed_version() {
  [ -x "$GAME/xonotic-linux64-dedicated" ] && [ -f "$VERSION_FILE" ] && tr -dc '0-9.' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed Xonotic $current."
    exit 0
  fi
  log "ERROR: $1 No Xonotic install to fall back to."
  exit 1
}

rm -rf /game/.xonotic-install.* /game/.xonotic-old
CURRENT=$(installed_version)
if [ "$CURRENT" == "$VERSION" ]; then
  log "Xonotic $CURRENT is installed and current."
  rm -rf "$DL"
  exit 0
fi

log "Installing Xonotic $VERSION (installed: ${CURRENT:-none})..."
# The site's list must name the same sha512 as the one pinned here (a changed file on the
# server is refused). If the list cannot be read, the pinned value alone decides.
LISTED=$(curl -fsS --max-time 30 "$SITE/xonotic-$VERSION.sha512" 2>/dev/null | awk -v f="$ZIP" '$2 == f { print $1; exit }' || true)
if [ -n "$LISTED" ] && [ "$LISTED" != "$SHA512" ]; then
  keep_installed "$SITE/xonotic-$VERSION.sha512 lists $LISTED for $ZIP, not the pinned $SHA512."
fi

mkdir -p "$DL"
PART="$DL/$ZIP.part"
if [ -f "$PART" ]; then
  log "Resuming the download at $(($(stat -c %s "$PART") / 1048576)) MB..."
fi
# The release is ~1.24 GB: allow an hour, and resume a cut transfer at the next start.
if ! curl -fsSL --max-time 3600 --retry 3 --retry-delay 5 -C - -o "$PART" "$SITE/$ZIP"; then
  keep_installed "Download of $SITE/$ZIP failed (the partial file is kept and resumed at the next start)."
fi
if [ "$(sha512sum "$PART" | cut -d' ' -f1)" != "$SHA512" ]; then
  rm -f "$PART"
  keep_installed "The download of $ZIP did not match the pinned sha512 (deleted)."
fi
log "Checksum OK (sha512 ${SHA512:0:16}...)"

TMP="/game/.xonotic-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT
if ! unzip -q "$PART" -d "$TMP" \
  'Xonotic/xonotic-linux64-dedicated' \
  'Xonotic/key_0.d0pk' \
  'Xonotic/COPYING' 'Xonotic/GPL-2' 'Xonotic/GPL-3' \
  'Xonotic/data/font-*.pk3' \
  'Xonotic/data/xonotic-*-data.pk3' \
  'Xonotic/data/xonotic-*-maps.pk3' \
  'Xonotic/data/xonotic-*-nexcompat.pk3' \
  'Xonotic/data/xonotic-*-xoncompat.pk3'; then
  keep_installed "Unpacking $ZIP failed."
fi
NEW="$TMP/Xonotic"
if [ ! -x "$NEW/xonotic-linux64-dedicated" ] || ! ls "$NEW"/data/xonotic-*-maps.pk3 >/dev/null 2>&1 ||
  ! ls "$NEW"/data/xonotic-*-data.pk3 >/dev/null 2>&1; then
  keep_installed "The $ZIP archive has no Linux server binary or game data."
fi
echo "$VERSION" >"$NEW/.bipops-version"

# Swap in the checked build. Two renames on one filesystem: the old install stays whole
# until the new one is in place.
if [ -d "$GAME" ]; then
  mv "$GAME" /game/.xonotic-old
fi
mv "$NEW" "$GAME"
rm -rf /game/.xonotic-old "$DL"

log "Xonotic $VERSION installed successfully ($(du -sm "$GAME" | cut -f1) MB)"
