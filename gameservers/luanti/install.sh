#!/bin/bash
set -e

# Luanti game installer for BipOps. Runs at every container start (update-game) as bipops.
#
# The engine is not downloaded here: luantiserver is built from the tagged upstream source
# into the image (/opt/luanti, Dockerfile stage luanti-builder). Luanti ships without a game,
# so this script installs the one the world uses:
#
# - An existing world keeps its own game (gameid in world/world.mt). LUANTI_GAME only picks
#   the game of a NEW world: a world must never be opened with a different game.
# - The game comes from ContentDB (content.luanti.org), the project's official content
#   service: the newest release whose minimum engine version this engine meets. Every
#   download is checked against the sha256 ContentDB lists for the release, unpacked next
#   to the installed copy, and swapped in only when its game.conf is there. If ContentDB
#   cannot be reached or a download fails, the installed copy is kept.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

. /gameservers/luanti/games.sh

DATA=/game/luanti-data
API=https://content.luanti.org/api/packages

log() { echo "[luanti-install] $*"; }

version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

WORLD_GAMEID=$(world_gameid "$DATA/world")
if [ -n "$WORLD_GAMEID" ]; then
  INFO=$(game_info "$WORLD_GAMEID")
  if [ -z "$INFO" ]; then
    log "ERROR: the world was made with the game '$WORLD_GAMEID', which BipOps does not install."
    exit 1
  fi
else
  INFO=$(game_info "${LUANTI_GAME:-voxelibre}")
  if [ -z "$INFO" ]; then
    log "WARNING: unknown game '${LUANTI_GAME}'; using voxelibre."
    INFO=$(game_info voxelibre)
  fi
fi
read -r KEY PACKAGE FOLDER GAMEID <<<"$INFO"
DEST="$LUANTI_GAMES_DIR/$FOLDER"
MARK="$LUANTI_GAMES_DIR/.$FOLDER.release"

keep_installed() {
  if [ -f "$DEST/game.conf" ]; then
    log "$1 Keeping the installed $KEY ($(cat "$MARK" 2>/dev/null || echo unknown release))."
    exit 0
  fi
  log "ERROR: $1 No $KEY install to fall back to."
  exit 1
}

ENGINE=$(engine_version)
[ -n "$ENGINE" ] || keep_installed "The Luanti server in /opt/luanti does not report a version."
mkdir -p "$LUANTI_GAMES_DIR"

RELEASES=$(curl -fsS --max-time 60 "$API/$PACKAGE/releases/" 2>/dev/null) || RELEASES=""
# Newest first; the first one this engine can run.
TARGET=""
while IFS=$'\t' read -r id _ min _ _; do
  [ -n "$id" ] || continue
  if [ -n "$min" ] && version_lt "$ENGINE" "$min"; then
    continue
  fi
  TARGET="$id"
  break
done < <(printf '%s' "$RELEASES" | jq -r '.[] | [(.id|tostring), .name, (.min_minetest_version.name // ""),
  .sha256, .url] | @tsv' 2>/dev/null)
[ -n "$TARGET" ] || keep_installed "Could not find a $KEY release for Luanti $ENGINE on ContentDB."

read -r NAME SHA URL < <(printf '%s' "$RELEASES" | jq -r --argjson id "$TARGET" \
  '.[] | select(.id == $id) | [.name, .sha256, .url] | map(gsub("\\s"; "_")) | join(" ")')
INSTALLED=$(cat "$MARK" 2>/dev/null || true)
if [ -f "$DEST/game.conf" ] && [ "$INSTALLED" == "$TARGET $NAME" ]; then
  log "$KEY $NAME (ContentDB release $TARGET) is installed and current."
  exit 0
fi
if ! [[ "$SHA" =~ ^[0-9a-f]{64}$ ]] || [[ "$URL" != https://* ]]; then
  keep_installed "ContentDB lists no checksum or download for $KEY release $TARGET."
fi

log "Installing $KEY $NAME (ContentDB release $TARGET, installed: ${INSTALLED:-none})..."
TMP="/game/.luanti-install.$$"
rm -rf /game/.luanti-install.* /game/.luanti-old
mkdir -p "$TMP/unpack"
trap 'rm -rf "$TMP"' EXIT
if ! curl -fsSL --max-time 900 --retry 3 -o "$TMP/game.zip" "$URL"; then
  keep_installed "Download of $KEY $NAME failed."
fi
ACTUAL=$(sha256sum "$TMP/game.zip" | cut -d' ' -f1)
if [ "$ACTUAL" != "$SHA" ]; then
  keep_installed "Checksum mismatch for $KEY $NAME (expected sha256 $SHA, got $ACTUAL)."
fi
log "Checksum OK (sha256 $ACTUAL)"
if ! python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$TMP/game.zip" "$TMP/unpack"; then
  keep_installed "Unpacking $KEY $NAME failed."
fi
rm -f "$TMP/game.zip"
if [ ! -f "$TMP/unpack/$FOLDER/game.conf" ]; then
  keep_installed "The $KEY $NAME download has no $FOLDER/game.conf."
fi

# Two renames on one filesystem: the old copy stays whole until the new one is in place.
[ -d "$DEST" ] && mv "$DEST" /game/.luanti-old
mv "$TMP/unpack/$FOLDER" "$DEST"
rm -rf /game/.luanti-old
echo "$TARGET $NAME" >"$MARK"
log "$KEY $NAME installed (gameid $GAMEID)."
