#!/bin/bash
set -e

# Hypersomnia installer for BipOps.
#
# Hypersomnia (AGPL-3.0 code, CC0 game content) is not installed from Steam: the project publishes
# its headless Linux server as an AppImage at https://hypersomnia.io/builds/latest/ (no account),
# with a detached SSH signature next to it (.sig, namespace "self_updater") made with the project's
# signing key, the same key and check the game's own updater uses (src/signing_keys.h,
# src/application/main/verify_signature.h). This runs at every container start (update-game) as
# bipops:
#
# - It reads the newest version from version-Headless-AppImage.txt. Players' games update
#   themselves (Steam, or the game's own updater) and a server of another version refuses them, so
#   the server takes the newest version at each start. Nothing is downloaded when it is installed.
# - The AppImage and its .sig are downloaded and checked with ssh-keygen against the pinned key
#   below; the version the build itself reports (--version-line) must match the version file and
#   must not be older than the installed one (no rollback).
# - The AppImage is unpacked with its own runtime (--appimage-extract, no FUSE needed) next to the
#   old install and swapped in only when the server binary and the official arenas are there, so a
#   failed download or check never breaks the existing install. A cut download is resumed at the
#   next start (curl -C -); a file that fails the check is deleted.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

BASE="https://hypersomnia.io/builds/latest"
APPIMAGE=Hypersomnia-Headless.AppImage
# Hypersomnia's release signing key (src/signing_keys.h in the game's repository).
SIGNER='hypersomnia ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILOAjiu83c1VUMG7nIPxok0+yIxqLzPmcZk4Dyr6IiVX'
NAMESPACE=self_updater

GAME=/game/hypersomnia
DL=/game/.hypersomnia-download
VERSION_FILE="$GAME/.bipops-version"

log() { echo "[hypersomnia-install] $*"; }

clean_version() { head -n 1 | tr -dc '0-9.' | head -c 32; }

installed_version() {
  [ -x "$GAME/usr/bin/Hypersomnia" ] && [ -d "$GAME/usr/share/hypersomnia/content/arenas" ] &&
    [ -f "$VERSION_FILE" ] && clean_version <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed Hypersomnia $current."
    exit 0
  fi
  log "ERROR: $1 No Hypersomnia install to fall back to."
  exit 1
}

# Older first: "4.5.0" < "4.10.0".
version_lt() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]; }

rm -rf /game/.hypersomnia-install.* /game/.hypersomnia-old.*
CURRENT=$(installed_version)

LATEST=$(curl -fsSL --max-time 30 --retry 2 "$BASE/version-Headless-AppImage.txt" 2>/dev/null | clean_version || true)
if ! [[ "$LATEST" =~ ^[0-9]+(\.[0-9]+){1,3}$ ]]; then
  keep_installed "Could not read the newest version from $BASE/version-Headless-AppImage.txt."
fi
if [ "$CURRENT" == "$LATEST" ]; then
  log "Hypersomnia $CURRENT is installed and current."
  exit 0
fi
if [ -n "$CURRENT" ] && version_lt "$LATEST" "$CURRENT"; then
  keep_installed "The site lists $LATEST, older than the installed $CURRENT (not installed)."
fi

log "Installing Hypersomnia $LATEST (installed: ${CURRENT:-none})..."
mkdir -p "$DL"
PART="$DL/$APPIMAGE.part"
# A partial file of another version cannot be resumed.
if [ -f "$DL/version" ] && [ "$(clean_version <"$DL/version")" != "$LATEST" ]; then
  rm -f "$PART"
fi
echo "$LATEST" >"$DL/version"
if ! curl -fsSL --max-time 900 --retry 3 --retry-delay 5 -C - -o "$PART" "$BASE/$APPIMAGE"; then
  keep_installed "Download of $BASE/$APPIMAGE failed (the partial file is kept and resumed at the next start)."
fi
if ! curl -fsSL --max-time 30 --retry 2 -o "$DL/$APPIMAGE.sig" "$BASE/$APPIMAGE.sig"; then
  keep_installed "Download of $BASE/$APPIMAGE.sig failed."
fi
echo "$SIGNER" >"$DL/allowed_signers"
if ! ssh-keygen -Y verify -f "$DL/allowed_signers" -I hypersomnia -n "$NAMESPACE" \
  -s "$DL/$APPIMAGE.sig" <"$PART" >"$DL/verify.log" 2>&1; then
  log "Signature check output: $(head -c 300 "$DL/verify.log" | tr '\n' ' ')"
  rm -f "$PART"
  keep_installed "The download of $APPIMAGE does not carry a good signature from Hypersomnia's key (deleted)."
fi
log "Signature OK: $(head -n 1 "$DL/verify.log" | head -c 200)"

TMP="/game/.hypersomnia-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT
chmod 700 "$PART"
if ! (cd "$TMP" && "$PART" --appimage-extract >/dev/null); then
  keep_installed "Unpacking $APPIMAGE failed."
fi
NEW="$TMP/squashfs-root"
if [ ! -x "$NEW/usr/bin/Hypersomnia" ] || [ ! -f "$NEW/usr/share/hypersomnia/default_config.json" ] ||
  [ ! -d "$NEW/usr/share/hypersomnia/content/arenas" ]; then
  keep_installed "$APPIMAGE has no Hypersomnia server or no arenas."
fi
# The signed build says which version it is; it must be the one the version file named.
BUILT=$(cd "$NEW/usr/share/hypersomnia" && timeout 20 ../../bin/Hypersomnia --version-line 2>/dev/null | clean_version || true)
if [ "$BUILT" != "$LATEST" ]; then
  keep_installed "$APPIMAGE reports version '${BUILT:-none}', not $LATEST."
fi
echo "$LATEST" >"$NEW/.bipops-version"

# Swap in the checked build: two renames on one filesystem.
if [ -d "$GAME" ]; then
  mv "$GAME" "/game/.hypersomnia-old.$$"
fi
mv "$NEW" "$GAME"
rm -rf "/game/.hypersomnia-old.$$" "$DL"

log "Hypersomnia $LATEST installed successfully ($(du -sm "$GAME" | cut -f1) MB)"
