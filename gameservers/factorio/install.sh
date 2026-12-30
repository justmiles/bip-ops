#!/bin/bash
set -e

# Factorio headless server installer for BipOps.
#
# Wube publishes a free headless Linux build on factorio.com; it is not on Steam's
# anonymous servers. This runs at every container start (update-game) as bipops:
#
# - FACTORIO_VERSION=stable (default) follows the stable channel from
#   https://factorio.com/api/latest-releases, so a restart brings the server up to the
#   version Steam clients get. A pinned X.Y.Z (e.g. 2.1.27) installs exactly that build.
# - Every download is checked against Wube's sha256 list before it is used.
# - The new build is unpacked next to the old one and only swapped in after its own
#   `--version` reports the expected version, so a failed or partial download never
#   breaks the existing install. If factorio.com cannot be reached, the installed build
#   is kept.
# - A world never goes to an older version: start.sh records the newest version that
#   ran the world in $DATA/.world-version, and an older target is refused (Factorio
#   cannot load a save from a newer version).
#
# update-game ignores this script's exit status, so start.sh checks the install again.

GAME=/game/factorio
DATA=/game/factorio-data
BIN="$GAME/bin/x64/factorio"
API="https://factorio.com/api/latest-releases"
SUMS="https://factorio.com/download/sha256sums/"
WORLD_VERSION_FILE="$DATA/.world-version"

REQUEST="${FACTORIO_VERSION:-stable}"
REQUEST="${REQUEST,,}"
REQUEST="${REQUEST//[[:space:]]/}"

log() { echo "[factorio-install] $*"; }

installed_version() {
  [ -x "$BIN" ] || return 0
  "$BIN" --version 2>/dev/null | sed -n 's/^Version: \([0-9][0-9.]*\) .*/\1/p' | head -n 1
}

# version_lt A B: true when A is an older version than B.
version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed Factorio $current."
    exit 0
  fi
  log "ERROR: $1 No Factorio install to fall back to."
  exit 1
}

CURRENT=$(installed_version)

if [ "$REQUEST" == "stable" ] || [ -z "$REQUEST" ]; then
  TARGET=$(curl -fsS --max-time 30 "$API" 2>/dev/null | jq -r '.stable.headless // empty' 2>/dev/null) || true
  if ! [[ "$TARGET" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    keep_installed "Could not read the stable version from factorio.com."
  fi
  log "Stable Factorio headless version: $TARGET"
elif [[ "$REQUEST" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  TARGET="$REQUEST"
  log "Pinned Factorio version: $TARGET"
else
  keep_installed "Invalid FACTORIO_VERSION '$REQUEST' (use stable or X.Y.Z)."
fi

WORLD_VERSION=""
[ -f "$WORLD_VERSION_FILE" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$WORLD_VERSION_FILE")
if [ -n "$WORLD_VERSION" ] && version_lt "$TARGET" "$WORLD_VERSION"; then
  keep_installed "Refusing Factorio $TARGET: the world was last run by $WORLD_VERSION, and an older version cannot load it. Set the version to $WORLD_VERSION or newer, or stable."
fi

if [ "$CURRENT" == "$TARGET" ]; then
  log "Factorio $CURRENT is installed and current."
  exit 0
fi

log "Installing Factorio $TARGET (installed: ${CURRENT:-none})..."
TMP="/game/.factorio-install.$$"
rm -rf /game/.factorio-install.* /game/.factorio-old
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

# The checksum list names Linux x64 headless archives factorio-headless_linux_<v>.tar.xz
# (2.x) or factorio_headless_x64_<v>.tar.xz (1.x).
EXPECTED=$(curl -fsS --max-time 60 "$SUMS" 2>/dev/null |
  awk -v v="$TARGET" '$2 == "factorio-headless_linux_" v ".tar.xz" || $2 == "factorio_headless_x64_" v ".tar.xz" { print $1; exit }') || true
if ! [[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]]; then
  keep_installed "No sha256 for Factorio $TARGET in $SUMS (unknown version, or factorio.com unreachable)."
fi

if ! curl -fsSL --max-time 900 --retry 3 -o "$TMP/factorio.tar.xz" \
  "https://factorio.com/get-download/${TARGET}/headless/linux64"; then
  keep_installed "Download of Factorio $TARGET failed."
fi

ACTUAL=$(sha256sum "$TMP/factorio.tar.xz" | cut -d' ' -f1)
if [ "$ACTUAL" != "$EXPECTED" ]; then
  keep_installed "Checksum mismatch for Factorio $TARGET (expected $EXPECTED, got $ACTUAL)."
fi
log "Checksum OK ($ACTUAL)"

if ! tar -xJf "$TMP/factorio.tar.xz" -C "$TMP" factorio; then
  keep_installed "Unpacking Factorio $TARGET failed."
fi
rm -f "$TMP/factorio.tar.xz"

NEW_VERSION=$("$TMP/factorio/bin/x64/factorio" --version 2>/dev/null | sed -n 's/^Version: \([0-9][0-9.]*\) .*/\1/p' | head -n 1)
if [ "$NEW_VERSION" != "$TARGET" ]; then
  keep_installed "The unpacked build reports version '${NEW_VERSION:-none}', not $TARGET."
fi

# Swap in the checked build. Two renames on one filesystem: the old install stays whole
# until the new one is in place.
if [ -d "$GAME" ]; then
  mv "$GAME" /game/.factorio-old
fi
mv "$TMP/factorio" "$GAME"
rm -rf /game/.factorio-old

log "Factorio $TARGET installed successfully"
