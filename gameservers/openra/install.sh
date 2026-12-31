#!/bin/bash
set -e

# OpenRA installer for BipOps.
#
# OpenRA is not on Steam. The project publishes one Linux AppImage per game (Red Alert, Tiberian
# Dawn, Dune 2000) on its GitHub releases (https://github.com/OpenRA/OpenRA/releases); no account
# is needed. Each AppImage carries the whole engine with a self-contained .NET 6 runtime, the
# dedicated server (OpenRA.Server) and that game's mod. This runs at every container start
# (update-game) as bipops:
#
# - The release is pinned (stable releases are rare; playtests are never used) and so is the
#   sha256 of each AppImage. GitHub lists no digest for these assets, so the release's own .zsync
#   file is read too: its SHA-1 must agree with the download when it can be read.
# - Only the game selected by OPENRA_GAME (ra, cnc, d2k) is installed, in /game/openra/<game>.
#   Nothing is downloaded when that game is already installed at the pinned release.
# - The AppImage is unpacked with its own runtime (--appimage-extract, no FUSE needed) and only
#   what the server needs is kept: the engine and its libraries, and from the mod folders the
#   rules, scripts, translations and maps (map.yaml, map.bin, map.png and Lua: what the map
#   hash covers). The fonts, sounds, sprites and palettes are client-only and left out (see
#   README "Licences"). OpenRA's own lint gives the same result on this set as on the full one.
#   Of the maps, only lobby maps made for OpenRA are kept: the campaign missions and the menu
#   map cannot be played on a dedicated server, and maps by "Westwood Studios" are conversions
#   of EA's original maps (openra-config.py prunemaps).
# - The new build is unpacked next to the old one and swapped in only when the server binary
#   and the mod are there, so a failed download never breaks the existing install. A cut
#   download is resumed at the next start (curl -C -); a file that fails the check is deleted.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

RELEASE=release-20250330
# sha256 of each AppImage of release-20250330 (checked 2026-12-31 against full downloads; the
# SHA-1s match the release's .zsync files).
declare -A FILE=(
  [ra]=OpenRA-Red-Alert-x86_64.AppImage
  [cnc]=OpenRA-Tiberian-Dawn-x86_64.AppImage
  [d2k]=OpenRA-Dune-2000-x86_64.AppImage
)
declare -A SHA256=(
  [ra]=3cb71c7428188c8526dd8916993fc16fa17ba5f28a35968a8267f3db9f2186fe
  [cnc]=b3d202d1bf701be5989c41c256d19bd2b1788694df01e343ade865cf1190706b
  [d2k]=7585986bf0cd488debaec3fadf853c1901003eff945dbad5de95b0b6bd781a67
)
BASE="https://github.com/OpenRA/OpenRA/releases/download/$RELEASE"

log() { echo "[openra-install] $*"; }

MOD=$(printf '%s' "${OPENRA_GAME:-ra}" | tr -dc 'a-z0-9')
if [ -z "${FILE[$MOD]}" ]; then
  log "Unknown OPENRA_GAME '$MOD' (ra, cnc or d2k); installing Red Alert."
  MOD=ra
fi
GAME="/game/openra/$MOD"
DL=/game/.openra-download
VERSION_FILE="$GAME/.bipops-version"

installed_version() {
  [ -x "$GAME/OpenRA.Server" ] && [ -d "$GAME/mods/$MOD" ] && [ -f "$VERSION_FILE" ] && tr -dc 'a-z0-9-' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed OpenRA $current ($MOD)."
    exit 0
  fi
  log "ERROR: $1 No OpenRA install for $MOD to fall back to."
  exit 1
}

rm -rf /game/.openra-install.* /game/.openra-old.*
CURRENT=$(installed_version)
if [ "$CURRENT" == "$RELEASE" ]; then
  log "OpenRA $CURRENT ($MOD) is installed and current."
  exit 0
fi

APPIMAGE="${FILE[$MOD]}"
log "Installing OpenRA $RELEASE for $MOD (installed: ${CURRENT:-none})..."
mkdir -p "$DL" /game/openra
PART="$DL/$APPIMAGE.part"
if ! curl -fsSL --max-time 1800 --retry 3 --retry-delay 5 -C - -o "$PART" "$BASE/$APPIMAGE"; then
  keep_installed "Download of $BASE/$APPIMAGE failed (the partial file is kept and resumed at the next start)."
fi
if [ "$(sha256sum "$PART" | cut -d' ' -f1)" != "${SHA256[$MOD]}" ]; then
  rm -f "$PART"
  keep_installed "The download of $APPIMAGE did not match the pinned sha256 (deleted)."
fi
# The release's .zsync file names the SHA-1 of the AppImage. If it can be read it must agree.
LISTED=$(curl -fsSL --max-time 30 "$BASE/$APPIMAGE.zsync" 2>/dev/null | head -c 4096 | tr -d '\r' |
  awk -F': ' '/^SHA-1: / { print $2; exit } /^$/ { exit }' || true)
if [ -n "$LISTED" ] && [ "$LISTED" != "$(sha1sum "$PART" | cut -d' ' -f1)" ]; then
  rm -f "$PART"
  keep_installed "$APPIMAGE.zsync lists SHA-1 $LISTED, which does not match the download (deleted)."
fi
log "Checksum OK (sha256 ${SHA256[$MOD]:0:16}...${LISTED:+, zsync SHA-1 agrees})"

TMP="/game/.openra-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT
chmod 700 "$PART"
if ! (cd "$TMP" && "$PART" --appimage-extract 'usr/lib/openra/*' >/dev/null); then
  keep_installed "Unpacking $APPIMAGE failed."
fi
NEW="$TMP/squashfs-root/usr/lib/openra"
if [ ! -x "$NEW/OpenRA.Server" ] || [ ! -f "$NEW/mods/$MOD/mod.yaml" ] || [ ! -d "$NEW/mods/$MOD/maps" ]; then
  keep_installed "$APPIMAGE has no OpenRA server or no $MOD mod."
fi

# Keep only what the server reads. Folders stay (mod.yaml mounts them by name, even empty).
rm -f "$NEW/global mix database.dat"
find "$NEW/mods" -type f | while IFS= read -r f; do
  case "${f#"$NEW"/}" in
    *.yaml | *.lua | *.ftl | *.oramap) ;;
    mods/*/maps/*/*.bin | mods/*/maps/*/map.png) ;;
    *) rm -f -- "$f" ;;
  esac
done
if ! MAPS=$(python3 -I /gameservers/openra/openra-config.py prunemaps "$NEW/mods/$MOD"); then
  keep_installed "$APPIMAGE has no lobby maps to offer."
fi
log "Maps: $MAPS"
echo "$RELEASE" >"$NEW/.bipops-version"

# Swap in the checked build: two renames on one filesystem.
if [ -d "$GAME" ]; then
  mv "$GAME" "/game/.openra-old.$$"
fi
mv "$NEW" "$GAME"
rm -rf "/game/.openra-old.$$" "$DL"

log "OpenRA $RELEASE ($MOD) installed successfully ($(du -sm "$GAME" | cut -f1) MB)"
