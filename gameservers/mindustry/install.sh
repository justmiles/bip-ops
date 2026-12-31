#!/bin/bash
set -e

# Mindustry server installer for BipOps.
#
# Mindustry (GPL-3) publishes its headless server, server-release.jar (~19 MB, plain Java), on
# the project's own GitHub releases. No account is needed. GitHub's release API lists a sha256
# digest for every release file. This runs at every container start (update-game) as bipops:
#
# - MINDUSTRY_VERSION=stable (default) follows the newest release that is not a pre-release
#   (GitHub's /releases/latest), so a restart brings the server to the build players get. A
#   pinned build (e.g. 160.9 or v160.9) installs exactly that release.
# - Every download is checked against GitHub's sha256 digest before it is used.
# - The new jar is downloaded next to the old one and only swapped in after it is checked, so a
#   failed or partial download never breaks the existing install. If GitHub cannot be reached
#   (or rate-limits us), the installed build is kept.
# - A world never goes to an older build: start.sh records the newest build that ran the world
#   in $DATA/.world-version, and an older target is refused.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

GAME=/game/mindustry
DATA=/game/mindustry-data
API=https://api.github.com/repos/Anuken/Mindustry/releases
JAR="$GAME/server-release.jar"
VERSION_FILE="$GAME/.bipops-version"
WORLD_VERSION_FILE="$DATA/.world-version"

REQUEST="${MINDUSTRY_VERSION:-stable}"
REQUEST="${REQUEST,,}"
REQUEST="${REQUEST//[[:space:]]/}"
REQUEST="${REQUEST#v}"

log() { echo "[mindustry-install] $*"; }

# version_lt A B: true when A is an older build than B (160.9 < 160.10 < 161).
version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

installed_version() {
  [ -s "$JAR" ] && [ -f "$VERSION_FILE" ] && tr -dc '0-9.' <"$VERSION_FILE"
  return 0
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed Mindustry build $current."
    exit 0
  fi
  log "ERROR: $1 No Mindustry install to fall back to."
  exit 1
}

mkdir -p "$GAME"
rm -f "$GAME"/.download.*

if [ "$REQUEST" == "stable" ] || [ -z "$REQUEST" ]; then
  RELEASE=$(curl -fsS --max-time 30 -H 'Accept: application/vnd.github+json' "$API/latest" 2>/dev/null) ||
    keep_installed "Could not read the latest Mindustry release from GitHub."
elif [[ "$REQUEST" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
  RELEASE=$(curl -fsS --max-time 30 -H 'Accept: application/vnd.github+json' "$API/tags/v$REQUEST" 2>/dev/null) ||
    keep_installed "Could not read Mindustry release v$REQUEST from GitHub (unknown build, or GitHub is unreachable)."
else
  keep_installed "Invalid MINDUSTRY_VERSION '$MINDUSTRY_VERSION' (use stable or a build such as 160.9)."
fi

TAG=$(jq -r '.tag_name // ""' <<<"$RELEASE")
PRERELEASE=$(jq -r '.prerelease' <<<"$RELEASE")
TARGET="${TAG#v}"
if ! [[ "$TARGET" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
  keep_installed "The release has an unexpected tag '$TAG'."
fi
if [ "$PRERELEASE" == "true" ]; then
  # /releases/latest never returns one; a pinned pre-release is allowed but said.
  log "Note: v$TARGET is a pre-release."
fi
log "Mindustry release: v$TARGET"

WORLD_VERSION=""
[ -f "$WORLD_VERSION_FILE" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$WORLD_VERSION_FILE")
if [ -n "$WORLD_VERSION" ] && version_lt "$TARGET" "$WORLD_VERSION"; then
  keep_installed "Refusing Mindustry $TARGET: the world was last run by build $WORLD_VERSION, and an older build must not open it. Set the version to $WORLD_VERSION or newer, or stable."
fi

CURRENT=$(installed_version)
if [ "$CURRENT" == "$TARGET" ]; then
  log "Mindustry build $CURRENT is installed and current."
  exit 0
fi

URL=$(jq -r '.assets[] | select(.name == "server-release.jar") | .browser_download_url' <<<"$RELEASE" | head -n 1)
EXPECTED=$(jq -r '.assets[] | select(.name == "server-release.jar") | .digest // ""' <<<"$RELEASE" | head -n 1)
EXPECTED="${EXPECTED#sha256:}"
if [ -z "$URL" ] || ! [[ "$EXPECTED" =~ ^[0-9a-f]{64}$ ]]; then
  keep_installed "Release v$TARGET has no server-release.jar with a sha256 digest."
fi
case "$URL" in
https://github.com/Anuken/Mindustry/releases/download/*) ;;
*) keep_installed "Unexpected download URL for v$TARGET." ;;
esac

log "Installing Mindustry build $TARGET (installed: ${CURRENT:-none})..."
TMP="$GAME/.download.$$"
trap 'rm -f "$TMP"' EXIT
if ! curl -fsSL --max-time 900 --retry 3 -o "$TMP" "$URL"; then
  keep_installed "Download of Mindustry $TARGET failed."
fi
GOT=$(sha256sum "$TMP" | cut -d' ' -f1)
if [ "$GOT" != "$EXPECTED" ]; then
  keep_installed "The download of Mindustry $TARGET has sha256 $GOT, not $EXPECTED."
fi
# A jar is a zip: check it is whole and is the server.
if ! unzip -l "$TMP" 2>/dev/null | grep -q 'mindustry/server/ServerLauncher.class'; then
  keep_installed "The download of Mindustry $TARGET is not a Mindustry server jar."
fi
log "Checksum OK ($EXPECTED)"

# Swap in the checked jar: a rename on one filesystem, the old jar stays whole until then.
mv -f "$TMP" "$JAR"
echo "$TARGET" >"$VERSION_FILE"
log "Mindustry build $TARGET installed successfully"
