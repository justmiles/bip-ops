#!/bin/bash
set -e

# Terraria dedicated server installer for BipOps.
# Downloads the official Linux server zip from terraria.org (no Steam login).
# TERRARIA_VERSION pins a release by its file number (e.g. 1462 = 1.4.6.2);
# the default "latest" asks terraria.org for the current file name.

cd /game

VERSION="${TERRARIA_VERSION:-latest}"
VERSION_FILE="/game/.terraria_version"
API="https://terraria.org/api"

if [ "$VERSION" == "latest" ]; then
  ZIP_NAME=$(curl -fsSL "$API/get/dedicated-servers-names" | jq -r '.[0]')
  VERSION="${ZIP_NAME#terraria-server-}"
  VERSION="${VERSION%.zip}"
  echo "Latest Terraria server: $VERSION"
fi

if ! [[ "$VERSION" =~ ^[0-9]+$ ]]; then
  echo "ERROR: invalid Terraria server version '$VERSION'"
  exit 1
fi

if [ -f "$VERSION_FILE" ] && [ -x /game/server/TerrariaServer.bin.x86_64 ] &&
  [ "$(cat "$VERSION_FILE")" == "$VERSION" ]; then
  echo "No update available. Current version: $VERSION"
  exit 0
fi

echo "Downloading Terraria server $VERSION..."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "$TMP/server.zip" "$API/download/pc-dedicated-server/terraria-server-${VERSION}.zip"
unzip -q "$TMP/server.zip" "${VERSION}/Linux/*" -d "$TMP"

rm -rf /game/server
mv "$TMP/${VERSION}/Linux" /game/server
chmod +x /game/server/TerrariaServer /game/server/TerrariaServer.bin.x86_64

echo "$VERSION" >"$VERSION_FILE"
echo "Terraria server $VERSION installed successfully"
