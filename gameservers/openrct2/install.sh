#!/bin/bash
set -e

# OpenRCT2 installer for BipOps.
#
# OpenRCT2 (GPL-3) publishes a Linux build per Ubuntu release on its GitHub releases, with a
# sha256sums.txt next to it. No account is needed. This runs at every container start
# (update-game) as bipops:
#
# - OPENRCT2_VERSION=latest (default) follows GitHub's latest release, so a restart brings the
#   server to the version players download from openrct2.org. Players must run exactly the
#   server's version. A pinned version (e.g. 0.5.8) installs exactly that release.
# - The tarball must match both GitHub's asset digest and the release's sha256sums.txt.
# - The new build is unpacked next to the old one, cut down to what a headless server uses,
#   checked with `openrct2-cli --version`, and only then swapped in. If GitHub cannot be
#   reached, the installed build is kept.
# - A park never goes to an older version: start.sh records the newest version that ran the
#   park in $DATA/.park-version, and an older target is refused. Before a park moves to a new
#   version, its saves are copied to $DATA/upgrade-backups/<old version>/.
#
# Kept from the release: openrct2-cli + libopenrct2.so, doc/ (licences), data/language,
# data/object, data/scenario_patches. Dropped: the GUI binary, graphics (g2.dat, tracks.dat,
# fonts, palettes, shaders), sound and music (assetpack, OpenSound/OpenMusic) and the title
# sequences. The image data inside the .parkobj objects is dropped too (strip-objects.py): a
# headless OpenRCT2 never loads object images, and part of it is preview art from the
# original games. One community park from the title sequence (CC BY 4.0) is kept as
# data/bipops/source.park: start.sh turns it into an empty starting park.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

GAME=/game/openrct2
DATA=/game/openrct2-data
API=https://api.github.com/repos/OpenRCT2/OpenRCT2/releases
PARK_VERSION_FILE="$DATA/.park-version"
VERSION_FILE="$GAME/.bipops-version"
SOURCE_PARK="Grand Valley Amusement Park by Ruminator.park"

REQUEST="${OPENRCT2_VERSION:-latest}"
REQUEST="${REQUEST,,}"
REQUEST="${REQUEST//[[:space:]]/}"
REQUEST="${REQUEST#v}"

log() { echo "[openrct2-install] $*"; }

version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

installed_version() {
  [ -x "$GAME/openrct2-cli" ] && [ -f "$VERSION_FILE" ] && tr -dc '0-9A-Za-z.-' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed OpenRCT2 $current."
    exit 0
  fi
  log "ERROR: $1 No OpenRCT2 install to fall back to."
  exit 1
}

ulimit -c 0
rm -rf /game/.openrct2-install.* /game/.openrct2-old
CURRENT=$(installed_version)

if [ "$REQUEST" == "latest" ] || [ -z "$REQUEST" ]; then
  URL="$API/latest"
elif [[ "$REQUEST" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  URL="$API/tags/v$REQUEST"
else
  keep_installed "Invalid OPENRCT2_VERSION '$REQUEST' (use latest or a release such as 0.5.8)."
fi

RELEASE=$(curl -fsS --max-time 30 -H 'Accept: application/vnd.github+json' "$URL" 2>/dev/null) ||
  keep_installed "Could not read the release from $URL."
TAG=$(jq -r '.tag_name // empty' <<<"$RELEASE")
TARGET="${TAG#v}"
if ! [[ "$TARGET" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  keep_installed "Unexpected release tag '$TAG' from $URL."
fi
log "Target OpenRCT2 version: $TARGET"

PARK_VERSION=""
[ -f "$PARK_VERSION_FILE" ] && PARK_VERSION=$(tr -dc '0-9.' <"$PARK_VERSION_FILE")
if [ -n "$PARK_VERSION" ] && version_lt "$TARGET" "$PARK_VERSION"; then
  keep_installed "Refusing OpenRCT2 $TARGET: the park was last run by $PARK_VERSION, and an older version must not open it. Set the version to $PARK_VERSION or newer, or latest."
fi

if [ "$CURRENT" == "$TARGET" ]; then
  log "OpenRCT2 $CURRENT is installed and current."
  exit 0
fi

FILE="OpenRCT2-v$TARGET-Linux-noble-x86_64.tar.gz"
SUMS="OpenRCT2-v$TARGET-sha256sums.txt"
asset_field() { jq -r --arg n "$1" --arg f "$2" '.assets[] | select(.name == $n) | .[$f] // empty' <<<"$RELEASE"; }
DIGEST=$(asset_field "$FILE" digest)
DIGEST="${DIGEST#sha256:}"
FILE_URL=$(asset_field "$FILE" browser_download_url)
SUMS_URL=$(asset_field "$SUMS" browser_download_url)
if ! [[ "$DIGEST" =~ ^[0-9a-f]{64}$ ]] || [ -z "$FILE_URL" ] || [ -z "$SUMS_URL" ]; then
  keep_installed "Release $TAG has no $FILE with a sha256 digest and $SUMS."
fi
LISTED=$(curl -fsSL --max-time 30 "$SUMS_URL" 2>/dev/null | awk -v f="$FILE" '{ n = $2; sub(/^\*?(\.\/)?/, "", n) } n == f { print $1; exit }')
if [ "$LISTED" != "$DIGEST" ]; then
  keep_installed "The sha256 of $FILE in $SUMS ('${LISTED:-none}') does not match GitHub's digest ($DIGEST)."
fi

log "Installing OpenRCT2 $TARGET (installed: ${CURRENT:-none})..."
TMP="/game/.openrct2-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

if ! curl -fsSL --max-time 900 --retry 3 -o "$TMP/openrct2.tar.gz" "$FILE_URL" ||
  [ "$(sha256sum "$TMP/openrct2.tar.gz" | cut -d' ' -f1)" != "$DIGEST" ]; then
  keep_installed "Download of $FILE failed or its sha256 did not match $DIGEST."
fi
log "Checksum OK ($DIGEST)"

if ! tar -xzf "$TMP/openrct2.tar.gz" -C "$TMP" || [ ! -x "$TMP/OpenRCT2/openrct2-cli" ]; then
  keep_installed "Unpacking $FILE failed."
fi
rm -f "$TMP/openrct2.tar.gz"
NEW="$TMP/OpenRCT2"

# Keep one CC BY 4.0 community park from the title sequence, with its credits.
mkdir -p "$NEW/data/bipops"
if ! unzip -q -o "$NEW/data/sequence/openrct2.parkseq" "$SOURCE_PARK" Credits.txt -d "$TMP/seq" ||
  [ ! -s "$TMP/seq/$SOURCE_PARK" ]; then
  keep_installed "The title sequence of $TARGET has no '$SOURCE_PARK'."
fi
mv "$TMP/seq/$SOURCE_PARK" "$NEW/data/bipops/source.park"
mv "$TMP/seq/Credits.txt" "$NEW/data/bipops/title-sequence-credits.txt"

# Cut the release down to what the headless server uses.
rm -rf "$NEW/openrct2" "$NEW/data/sequence" "$NEW/data/assetpack" "$NEW/data/shaders"
rm -f "$NEW/data/g2.dat" "$NEW/data/tracks.dat" "$NEW/data/fonts.dat" "$NEW/data/palettes.dat" \
  "$NEW/data/opensound.zip.zipversion" "$NEW/data/openmusic.zip.zipversion"
if ! python3 /gameservers/openrct2/strip-objects.py "$NEW/data/object"; then
  keep_installed "Removing the image data from the objects of $TARGET failed."
fi

# The first line of --version is "OpenRCT2, v<version> (<commit> on <branch>)".
NEW_VERSION=$(cd "$NEW" && HOME="$TMP" ./openrct2-cli --version 2>/dev/null | sed -n 's/^OpenRCT2, v\([0-9][0-9.]*\).*/\1/p' | head -n 1)
if [ "$NEW_VERSION" != "$TARGET" ]; then
  keep_installed "The unpacked build reports version '${NEW_VERSION:-none}', not $TARGET."
fi
echo "$TARGET" >"$NEW/.bipops-version"

# Copy the park's saves before a new version opens them (keeps the newest 3 copies).
if [ -n "$CURRENT" ] && [ -d "$DATA/save" ]; then
  BK="$DATA/upgrade-backups/$CURRENT"
  mkdir -p "$BK"
  find "$DATA/save" -maxdepth 2 -name '*.park' -exec cp -p {} "$BK/" \;
  log "Saves copied to $BK before moving from $CURRENT to $TARGET."
  find "$DATA/upgrade-backups" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' | sort -r -n | tail -n +4 | cut -d' ' -f2- | xargs -r rm -rf --
fi

# Two renames on one filesystem: the old install stays whole until the new one is in place.
if [ -d "$GAME" ]; then
  mv "$GAME" /game/.openrct2-old
fi
mv "$NEW" "$GAME"
rm -rf /game/.openrct2-old

log "OpenRCT2 $TARGET installed successfully"
