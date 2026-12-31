#!/bin/bash
set -e

# Unvanquished installer for BipOps.
#
# Unvanquished is not on Steam. The project publishes one "universal" release zip on GitHub
# (https://github.com/Unvanquished/Unvanquished/releases, ~627 MB, no account needed) holding a
# zip of the engine per system and the game packages (pkg/*.dpk), with a .sha512sum file next to
# it. This runs at every container start (update-game) as bipops:
#
# - The version and the zip's sha512 are pinned (the project's .sha512sum file must agree when
#   it can be read). Nothing is downloaded when the pinned version is installed.
# - The zip goes to /game/.unvanquished-download; a cut download is resumed at the next start
#   (curl -C -), a zip that fails the checksum is deleted, and the zip is deleted once unpacked.
# - Only what the Linux server needs is unpacked (~480 MB): the dedicated server, the NaCl
#   loader that runs the game logic, and the game packages each checked against the release's
#   pkg/md5sums list.
# - MAPS: only the eight stock maps whose files all carry licences that allow paid hosting are
#   installed (MAPS below). map-chasm (a CC BY-NC sound), map-perseus and map-yocto (Lunaran's
#   q4power textures: "You MAY NOT commercially exploit") are never unpacked, so no setting, vote
#   or admin command can load them. The other packages are the release's own, unchanged, so the
#   server matches the players' 0.56.2 clients exactly.
# - The new build is unpacked next to the old one and swapped in only when complete, so a failed
#   or partial download never breaks the existing install.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

VERSION=0.56.2
# sha512 of unvanquished_0.56.2.zip, from the release's unvanquished_0.56.2.sha512sum (checked
# 2026-12-31 against a full download, together with GitHub's sha256 asset digest).
SHA512=4d453e2991f433fe49aa0f767c842298dc71691640beb4d905ef9984fb9cdc08078dd037bdb35662800c9546dcf1234453a850f1164ca42e2521474c1fa70830
BASE="https://github.com/Unvanquished/Unvanquished/releases/download/v$VERSION"
ZIP="unvanquished_$VERSION.zip"
# The maps BipOps offers (keep in sync with start.sh and unvanquished-config.py).
MAPS="antares forlorn parpax plat23 spacetracks station15 thunder vega"

GAME=/game/unvanquished
DL=/game/.unvanquished-download
VERSION_FILE="$GAME/.bipops-version"

log() { echo "[unvanquished-install] $*"; }

installed_version() {
  [ -x "$GAME/daemonded" ] && [ -f "$VERSION_FILE" ] && tr -dc '0-9.' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed Unvanquished $current."
    exit 0
  fi
  log "ERROR: $1 No Unvanquished install to fall back to."
  exit 1
}

rm -rf /game/.unvanquished-install.* /game/.unvanquished-old
CURRENT=$(installed_version)
if [ "$CURRENT" == "$VERSION" ]; then
  log "Unvanquished $CURRENT is installed and current."
  rm -rf "$DL"
  exit 0
fi

log "Installing Unvanquished $VERSION (installed: ${CURRENT:-none})..."
LISTED=$(curl -fsSL --max-time 30 "$BASE/unvanquished_$VERSION.sha512sum" 2>/dev/null |
  awk -v f="$ZIP" '{ n = $2; sub(/^\*/, "", n) } n == f { print $1; exit }' || true)
if [ -n "$LISTED" ] && [ "$LISTED" != "$SHA512" ]; then
  keep_installed "The release's sha512sum file lists $LISTED for $ZIP, not the pinned $SHA512."
fi

mkdir -p "$DL"
PART="$DL/$ZIP.part"
if [ -f "$PART" ]; then
  log "Resuming the download at $(($(stat -c %s "$PART") / 1048576)) MB..."
fi
if ! curl -fsSL --max-time 3600 --retry 3 --retry-delay 5 -C - -o "$PART" "$BASE/$ZIP"; then
  keep_installed "Download of $BASE/$ZIP failed (the partial file is kept and resumed at the next start)."
fi
if [ "$(sha512sum "$PART" | cut -d' ' -f1)" != "$SHA512" ]; then
  rm -f "$PART"
  keep_installed "The download of $ZIP did not match the pinned sha512 (deleted)."
fi
log "Checksum OK (sha512 ${SHA512:0:16}...)"

TMP="/game/.unvanquished-install.$$"
mkdir -p "$TMP/x"
trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/unvanquished"
mkdir -p "$NEW/pkg"
PATTERNS=("unvanquished_$VERSION/linux-amd64.zip" "unvanquished_$VERSION/pkg/md5sums"
  "unvanquished_$VERSION/pkg/unvanquished_*.dpk" "unvanquished_$VERSION/pkg/res-*.dpk"
  "unvanquished_$VERSION/pkg/tex-*.dpk")
for m in $MAPS; do PATTERNS+=("unvanquished_$VERSION/pkg/map-${m}_*.dpk"); done
if ! unzip -q "$PART" -d "$TMP/x" "${PATTERNS[@]}"; then
  keep_installed "Unpacking $ZIP failed."
fi
SRC="$TMP/x/unvanquished_$VERSION"
if ! unzip -q "$SRC/linux-amd64.zip" -d "$NEW" daemonded nacl_helper_bootstrap nacl_loader irt_core-amd64.nexe; then
  keep_installed "The $ZIP archive has no Linux amd64 server."
fi
mv "$SRC"/pkg/*.dpk "$NEW/pkg/"
# Every package must be listed in the release's md5sums with the same md5, and exactly the
# offered maps must be there.
if ! (cd "$NEW/pkg" && for f in *.dpk; do grep -qxF "$(md5sum "$f" | cut -d' ' -f1) *$f" "$SRC/pkg/md5sums" || exit 1; done); then
  keep_installed "A game package did not match the release's pkg/md5sums."
fi
FOUND=$(cd "$NEW/pkg" && ls map-*.dpk | sed 's/^map-\(.*\)_[^_]*\.dpk$/\1/' | sort | tr '\n' ' ')
WANT=$(printf '%s\n' $MAPS | sort | tr '\n' ' ')
if [ "$FOUND" != "$WANT" ]; then
  keep_installed "The release's maps are not the expected ones (found: $FOUND)."
fi
if [ ! -f "$NEW/pkg/unvanquished_$VERSION.dpk" ]; then
  keep_installed "The $ZIP archive has no unvanquished_$VERSION.dpk."
fi
chmod 755 "$NEW/daemonded" "$NEW/nacl_helper_bootstrap" "$NEW/nacl_loader"
echo "$VERSION" >"$NEW/.bipops-version"

if [ -d "$GAME" ]; then
  mv "$GAME" /game/.unvanquished-old
fi
mv "$NEW" "$GAME"
rm -rf /game/.unvanquished-old "$DL"

log "Unvanquished $VERSION installed successfully ($(du -sm "$GAME" | cut -f1) MB, maps: $MAPS)"
