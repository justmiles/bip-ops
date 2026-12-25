#!/bin/bash
set -e

# Warzone 2100 installer for BipOps.
# Warzone 2100 is open source and not on Steam. The project publishes an
# Ubuntu 24.04 package on GitHub; this script unpacks it into /game/warzone2100
# (no root needed, so no apt). The shared libraries the package needs that the
# base image lacks (libzip, libprotobuf, libphysfs) are installed in the Dockerfile.
#
# WZ2100_VERSION pins the release. The default version is checked against its
# published sha256; any other version is checked against WZ2100_SHA256 when set.

cd /game

DEFAULT_VERSION="4.7.0"
DEFAULT_SHA256="5c6ad94cb6753cd8cfec9b38a4c0686d04802eaf1aa55289eda40d1f1709cd72"

VERSION="${WZ2100_VERSION:-$DEFAULT_VERSION}"
SHA256="${WZ2100_SHA256:-}"
if [ "$VERSION" == "$DEFAULT_VERSION" ] && [ -z "$SHA256" ]; then
  SHA256="$DEFAULT_SHA256"
fi

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "ERROR: invalid Warzone 2100 version '$VERSION' (expected X.Y.Z)"
  exit 1
fi

INSTALL_DIR=/game/warzone2100
VERSION_FILE="$INSTALL_DIR/.version"

if [ -f "$VERSION_FILE" ] && [ -x "$INSTALL_DIR/usr/bin/warzone2100" ] &&
  [ "$(cat "$VERSION_FILE")" == "$VERSION" ]; then
  echo "No update available. Current version: $VERSION"
  exit 0
fi

URL="https://github.com/Warzone2100/warzone2100/releases/download/${VERSION}/warzone2100_ubuntu24.04_amd64.deb"
DEB=/game/.warzone2100-download.deb
STAGE=/game/.warzone2100-new
trap 'rm -rf "$DEB" "$STAGE"' EXIT

echo "Downloading Warzone 2100 $VERSION..."
curl -fsSL --retry 3 -o "$DEB" "$URL"

if [ -n "$SHA256" ]; then
  echo "$SHA256  $DEB" | sha256sum -c -
else
  echo "WARNING: no sha256 for Warzone 2100 $VERSION; skipping checksum"
fi

rm -rf "$STAGE"
mkdir -p "$STAGE"
dpkg-deb -x "$DEB" "$STAGE"
"$STAGE/usr/bin/warzone2100" --version

rm -rf "$INSTALL_DIR"
mv "$STAGE" "$INSTALL_DIR"
echo "$VERSION" >"$VERSION_FILE"
echo "Warzone 2100 $VERSION installed successfully"
