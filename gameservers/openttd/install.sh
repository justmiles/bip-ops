#!/bin/bash
set -e

# OpenTTD installer for BipOps.
#
# OpenTTD publishes a generic Linux build (native x64, ~24 MB) and the OpenGFX base graphics
# on its own CDN, cdn.openttd.org, with a manifest.yaml per release that lists each file's
# sha256. No account is needed. This runs at every container start (update-game) as bipops:
#
# - OPENTTD_VERSION=stable (default) follows the stable channel from
#   https://cdn.openttd.org/openttd-releases/latest.yaml, so a restart brings the server to
#   the version Steam and openttd.org give players. A pinned version (e.g. 15.1) installs
#   exactly that release.
# - Every download is checked against the manifest's sha256 before it is used.
# - The new build is unpacked next to the old one and only swapped in after it starts and
#   reports the expected version, so a failed or partial download never breaks the existing
#   install. If the CDN cannot be reached, the installed build is kept.
# - A world never goes to an older version: start.sh records the newest version that ran the
#   world in $DATA/.world-version, and an older target is refused.
# - OpenGFX (the free base graphics; the original Transport Tycoon Deluxe files are never
#   used) follows its own stable channel the same way, into the config dir's baseset/.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

GAME=/game/openttd
CONF=/game/openttd-config
DATA=/game/openttd-data
CDN=https://cdn.openttd.org
WORLD_VERSION_FILE="$DATA/.world-version"
VERSION_FILE="$GAME/.bipops-version"

REQUEST="${OPENTTD_VERSION:-stable}"
REQUEST="${REQUEST,,}"
REQUEST="${REQUEST//[[:space:]]/}"

log() { echo "[openttd-install] $*"; }

# version_lt A B: true when A is an older version than B.
version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

# fetch_manifest <category> <version>: prints the release's manifest.yaml.
fetch_manifest() {
  curl -fsS --max-time 30 "$CDN/$1-releases/$2/manifest.yaml" 2>/dev/null
}
# manifest_sha256 <file id>: reads that file's sha256 from a manifest on stdin.
# Plain text, not yq: the image's yq reads "16.0" as a number (15.10 would become 15.1).
manifest_sha256() {
  awk -v id="$1" '
    /^- id: / { cur = $3; next }
    /^  sha256sum: / && cur == id { print $2; exit }
  '
}
# stable_version <category>: the stable version from the CDN's latest.yaml.
stable_version() {
  curl -fsS --max-time 30 "$CDN/$1-releases/latest.yaml" 2>/dev/null | awk '
    /^- version: / { v = $3; next }
    /^  name: stable$/ { print v; exit }
  '
}
# download <url> <file> <sha256>
download() {
  curl -fsSL --max-time 900 --retry 3 -o "$2" "$1" || return 1
  [ "$(sha256sum "$2" | cut -d' ' -f1)" == "$3" ]
}

# --- OpenGFX ---------------------------------------------------------------------------
# A failure here keeps the installed set; the engine install below still runs.
install_opengfx() {
  local target current tmp sha
  mkdir -p "$CONF/baseset"
  current=$(find "$CONF/baseset" -maxdepth 1 -name 'opengfx-*.tar' -printf '%f\n' | sed -n 's/^opengfx-\(.*\)\.tar$/\1/p' | sort -V | tail -n 1)
  target=$(stable_version opengfx)
  if ! [[ "$target" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    log "Could not read the stable OpenGFX version. Keeping ${current:+OpenGFX $current}${current:-no OpenGFX}."
    return 0
  fi
  if [ "$current" == "$target" ]; then
    log "OpenGFX $current is installed and current."
    return 0
  fi
  log "Installing OpenGFX $target (installed: ${current:-none})..."
  sha=$(fetch_manifest opengfx "$target" | manifest_sha256 "opengfx-$target-all.zip")
  if ! [[ "$sha" =~ ^[0-9a-f]{64}$ ]]; then
    log "No sha256 for OpenGFX $target. Keeping ${current:-no OpenGFX}."
    return 0
  fi
  tmp=$(mktemp -d /game/.opengfx-install.XXXXXX)
  if download "$CDN/opengfx-releases/$target/opengfx-$target-all.zip" "$tmp/gfx.zip" "$sha" &&
    unzip -q -o "$tmp/gfx.zip" -d "$tmp" && [ -s "$tmp/opengfx-$target.tar" ] &&
    tar -tf "$tmp/opengfx-$target.tar" | grep -q '/opengfx.obg$'; then
    mv "$tmp/opengfx-$target.tar" "$CONF/baseset/opengfx-$target.tar"
    find "$CONF/baseset" -maxdepth 1 -name 'opengfx-*.tar' ! -name "opengfx-$target.tar" -delete
    log "OpenGFX $target installed (sha256 $sha)"
  else
    log "Download or check of OpenGFX $target failed. Keeping ${current:-no OpenGFX}."
  fi
  rm -rf "$tmp"
}

installed_version() {
  [ -x "$GAME/openttd" ] && [ -f "$VERSION_FILE" ] && tr -dc '0-9A-Za-z.-' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed OpenTTD $current."
    exit 0
  fi
  log "ERROR: $1 No OpenTTD install to fall back to."
  exit 1
}

rm -rf /game/.openttd-install.* /game/.openttd-old /game/.opengfx-install.*
install_opengfx

CURRENT=$(installed_version)

if [ "$REQUEST" == "stable" ] || [ -z "$REQUEST" ]; then
  TARGET=$(stable_version openttd)
  if ! [[ "$TARGET" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    keep_installed "Could not read the stable OpenTTD version from $CDN."
  fi
  log "Stable OpenTTD version: $TARGET"
elif [[ "$REQUEST" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
  TARGET="$REQUEST"
  log "Pinned OpenTTD version: $TARGET"
else
  keep_installed "Invalid OPENTTD_VERSION '$REQUEST' (use stable or a release such as 16.0)."
fi

WORLD_VERSION=""
[ -f "$WORLD_VERSION_FILE" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$WORLD_VERSION_FILE")
if [ -n "$WORLD_VERSION" ] && version_lt "$TARGET" "$WORLD_VERSION"; then
  keep_installed "Refusing OpenTTD $TARGET: the world was last run by $WORLD_VERSION, and an older version must not open it. Set the version to $WORLD_VERSION or newer, or stable."
fi

if [ "$CURRENT" == "$TARGET" ]; then
  log "OpenTTD $CURRENT is installed and current."
  exit 0
fi

log "Installing OpenTTD $TARGET (installed: ${CURRENT:-none})..."
FILE="openttd-$TARGET-linux-generic-amd64.tar.xz"
EXPECTED=$(fetch_manifest openttd "$TARGET" | manifest_sha256 "$FILE")
if ! [[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]]; then
  keep_installed "No sha256 for $FILE in $CDN/openttd-releases/$TARGET/manifest.yaml (unknown version, or the CDN is unreachable)."
fi

TMP="/game/.openttd-install.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

if ! download "$CDN/openttd-releases/$TARGET/$FILE" "$TMP/openttd.tar.xz" "$EXPECTED"; then
  keep_installed "Download of OpenTTD $TARGET failed or its sha256 did not match $EXPECTED."
fi
log "Checksum OK ($EXPECTED)"

if ! tar -xJf "$TMP/openttd.tar.xz" -C "$TMP"; then
  keep_installed "Unpacking OpenTTD $TARGET failed."
fi
rm -f "$TMP/openttd.tar.xz"
NEW="$TMP/openttd-$TARGET-linux-generic-amd64"

# The first line of the help text is "OpenTTD <version>".
NEW_VERSION=$(HOME="$TMP" "$NEW/openttd" -h 2>/dev/null | sed -n 's/^OpenTTD \([0-9][0-9A-Za-z.-]*\)$/\1/p' | head -n 1)
if [ "$NEW_VERSION" != "$TARGET" ]; then
  keep_installed "The unpacked build reports version '${NEW_VERSION:-none}', not $TARGET."
fi
echo "$TARGET" >"$NEW/.bipops-version"

# Swap in the checked build. Two renames on one filesystem: the old install stays whole
# until the new one is in place.
if [ -d "$GAME" ]; then
  mv "$GAME" /game/.openttd-old
fi
mv "$NEW" "$GAME"
rm -rf /game/.openttd-old

log "OpenTTD $TARGET installed successfully"
