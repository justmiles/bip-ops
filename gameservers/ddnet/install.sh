#!/bin/bash
set -e

# DDNet installer for BipOps.
#
# DDNet publishes a Linux x86_64 build (client and server in one ~46 MB archive) on ddnet.org,
# with a SHA256 list for every download. No account is needed. This runs at every container
# start (update-game) as bipops:
#
# - DDNET_VERSION=stable (default) follows the newest release, read from
#   https://update.ddnet.org/update.json (the list the game's own updater reads; newest
#   first). A pinned version (e.g. 20.3) installs exactly that release.
# - The archive is checked against https://ddnet.org/downloads/sha256sums.txt before use.
# - The new build is unpacked next to the old one and only swapped in when the server binary
#   and its data are there, so a failed or partial download never breaks the existing install.
#   If ddnet.org cannot be reached, the installed build is kept.
# - The ranks database is never opened by an older version: start.sh records the newest
#   version that ran it in $DATA/.ranks-version, and an older target is refused.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

GAME=/game/ddnet
DATA=/game/ddnet-data
SITE=https://ddnet.org/downloads
UPDATE_JSON=https://update.ddnet.org/update.json
RANKS_VERSION_FILE="$DATA/.ranks-version"
VERSION_FILE="$GAME/.bipops-version"

REQUEST="${DDNET_VERSION:-stable}"
REQUEST="${REQUEST,,}"
REQUEST="${REQUEST//[[:space:]]/}"

log() { echo "[ddnet-install] $*"; }

# version_lt A B: true when A is an older version than B.
version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

installed_version() {
  [ -x "$GAME/DDNet-Server" ] && [ -f "$VERSION_FILE" ] && tr -dc '0-9.' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed DDNet $current."
    exit 0
  fi
  log "ERROR: $1 No DDNet install to fall back to."
  exit 1
}

rm -rf /game/.ddnet-install.* /game/.ddnet-old
CURRENT=$(installed_version)

if [ "$REQUEST" == "stable" ] || [ -z "$REQUEST" ]; then
  TARGET=$(curl -fsS --max-time 30 "$UPDATE_JSON" 2>/dev/null | jq -r '[.[] | select(.server == true)][0].version // empty' 2>/dev/null || true)
  if ! [[ "$TARGET" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    keep_installed "Could not read the newest DDNet version from $UPDATE_JSON."
  fi
  log "Newest DDNet release: $TARGET"
elif [[ "$REQUEST" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
  TARGET="$REQUEST"
  log "Pinned DDNet version: $TARGET"
else
  keep_installed "Invalid DDNET_VERSION '$REQUEST' (use stable or a release such as 20.3)."
fi

RANKS_VERSION=""
[ -f "$RANKS_VERSION_FILE" ] && RANKS_VERSION=$(tr -dc '0-9.' <"$RANKS_VERSION_FILE")
if [ -n "$RANKS_VERSION" ] && version_lt "$TARGET" "$RANKS_VERSION"; then
  keep_installed "Refusing DDNet $TARGET: the ranks database was last used by $RANKS_VERSION, and an older version must not open it. Set the version to $RANKS_VERSION or newer, or stable."
fi

if [ "$CURRENT" == "$TARGET" ]; then
  log "DDNet $CURRENT is installed and current."
  exit 0
fi

log "Installing DDNet $TARGET (installed: ${CURRENT:-none})..."
NAME="DDNet-$TARGET-linux_x86_64"
FILE="$NAME.tar.xz"
EXPECTED=$(curl -fsS --max-time 30 "$SITE/sha256sums.txt" 2>/dev/null | awk -v f="$FILE" '$2 == f { print $1; exit }' || true)
if ! [[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]]; then
  keep_installed "No sha256 for $FILE in $SITE/sha256sums.txt (unknown version, or ddnet.org is unreachable)."
fi

TMP="/game/.ddnet-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

if ! curl -fsSL --max-time 900 --retry 3 -o "$TMP/ddnet.tar.xz" "$SITE/$FILE" ||
  [ "$(sha256sum "$TMP/ddnet.tar.xz" | cut -d' ' -f1)" != "$EXPECTED" ]; then
  keep_installed "Download of DDNet $TARGET failed or its sha256 did not match $EXPECTED."
fi
log "Checksum OK ($EXPECTED)"

# Only the server, its data and the licence: the client, its Discord library and the map
# tools are not needed (~25 MB less on disk).
if ! tar -xJf "$TMP/ddnet.tar.xz" -C "$TMP" \
  "$NAME/DDNet-Server" "$NAME/data" "$NAME/storage.cfg" "$NAME/license.txt"; then
  keep_installed "Unpacking DDNet $TARGET failed."
fi
rm -f "$TMP/ddnet.tar.xz"
NEW="$TMP/$NAME"
if [ ! -x "$NEW/DDNet-Server" ] || [ ! -f "$NEW/data/maps/Tutorial.map" ]; then
  keep_installed "The DDNet $TARGET archive has no server binary or maps."
fi
# The game's own autoexec_server.cfg turns on cheats (sv_test_cmds 1) and adds votes that shut
# the server down; start.sh writes the server's config into its user dir instead, which the
# server reads first. Remove the stock one so it can never run.
rm -f "$NEW/data/autoexec_server.cfg"
echo "$TARGET" >"$NEW/.bipops-version"

# Swap in the checked build. Two renames on one filesystem: the old install stays whole
# until the new one is in place.
if [ -d "$GAME" ]; then
  mv "$GAME" /game/.ddnet-old
fi
mv "$NEW" "$GAME"
rm -rf /game/.ddnet-old

log "DDNet $TARGET installed successfully"
