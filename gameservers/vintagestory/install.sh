#!/bin/bash
set -e

# Vintage Story dedicated server installer for BipOps.
#
# Anego Studios publishes the Linux server on its own CDN (not on Steam). It needs no
# account to download. This runs at every container start (update-game) as bipops:
#
# - The version list is https://api.vintagestory.at/stable.json: every stable release with
#   the server archive's URL and md5. Every download is checked against that md5.
# - VINTAGESTORY_VERSION picks the version:
#     stable (default)  newest stable patch of the world's own X.Y line (1.22.x for a 1.22
#                       world); a new world gets the newest stable. A new minor version
#                       (1.22 -> 1.23) changes a world for good, so a plain restart never
#                       takes a world there: set "latest" or "1.23" for that.
#     latest            newest stable, crossing to a new minor version.
#     X.Y               newest stable patch of that line, e.g. 1.22.
#     X.Y.Z             exactly that stable release.
#   A world never goes to an older version: start.sh records the newest version that ran
#   the world in $DATA/.world-version, and an older target is refused.
# - The server is a framework-dependent .NET app. The .NET runtime it names in
#   VintagestoryServer.runtimeconfig.json (10.0 for 1.22) is installed under
#   /game/.dotnet/<channel> from Microsoft's release metadata, checked with its sha512.
#   A later game version that needs a newer .NET gets that channel installed first; the
#   old channel stays for the old install.
# - The new build is unpacked next to the old one and swapped in only after it reports
#   the expected version on the runtime it needs, so a failed or partial download never
#   breaks the existing install. If a site cannot be reached, the installed build is kept.
#
# update-game ignores this script's exit status, so start.sh checks the install again.

GAME=/game/vintagestory
DATA=/game/vintagestory-data
DOTNET_BASE=/game/.dotnet
API="https://api.vintagestory.at/stable.json"
DOTNET_META="https://builds.dotnet.microsoft.com/dotnet/release-metadata"
WORLD_VERSION_FILE="$DATA/.world-version"

REQUEST="${VINTAGESTORY_VERSION:-stable}"
REQUEST="${REQUEST,,}"
REQUEST="${REQUEST//[[:space:]]/}"

log() { echo "[vintagestory-install] $*"; }

# version_lt A B: true when A is an older version than B.
version_lt() {
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" == "$1" ]
}

# The .NET channel (e.g. 10.0) a build's runtimeconfig names.
dotnet_channel() {
  jq -r '.runtimeOptions.framework.version // .runtimeOptions.frameworks[0].version // empty' \
    "$1/VintagestoryServer.runtimeconfig.json" 2>/dev/null | sed -n 's/^\([0-9]*\.[0-9]*\)\..*/\1/p'
}

# Version a build reports with --version (a bare "1.22.8" line) on its own runtime.
build_version() { # <dir>
  local channel
  channel=$(dotnet_channel "$1")
  [ -n "$channel" ] && [ -x "$DOTNET_BASE/$channel/dotnet" ] || return 0
  (cd "$1" && DOTNET_ROOT="$DOTNET_BASE/$channel" DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    timeout 60 "$DOTNET_BASE/$channel/dotnet" VintagestoryServer.dll --version 2>/dev/null) |
    tr -d '\r' | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1
}

installed_version() {
  [ -f "$GAME/VintagestoryServer.dll" ] || return 0
  build_version "$GAME"
}

keep_installed() {
  local current
  current=$(installed_version)
  if [ -n "$current" ]; then
    log "$1 Keeping installed Vintage Story $current."
    exit 0
  fi
  log "ERROR: $1 No Vintage Story install to fall back to."
  exit 1
}

# ensure_dotnet <channel>: newest .NET runtime of that channel in $DOTNET_BASE/<channel>.
# Returns non-zero only when there is no usable runtime for the channel afterwards.
ensure_dotnet() {
  local channel="$1" dir="$DOTNET_BASE/$1" meta latest url hash current tmp
  current=""
  [ -x "$dir/dotnet" ] && current=$(ls "$dir/shared/Microsoft.NETCore.App" 2>/dev/null | sort -V | tail -n 1)
  meta=$(curl -fsS --max-time 60 "$DOTNET_META/$channel/releases.json" 2>/dev/null) || meta=""
  latest=$(printf '%s' "$meta" | jq -r '."latest-runtime" // empty' 2>/dev/null) || latest=""
  if ! [[ "$latest" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    if [ -n "$current" ]; then
      log "Could not read the .NET $channel release list; keeping .NET $current."
      return 0
    fi
    log "ERROR: could not read the .NET $channel release list from $DOTNET_META."
    return 1
  fi
  if [ "$current" == "$latest" ]; then
    return 0
  fi
  read -r url hash < <(printf '%s' "$meta" | jq -r --arg v "$latest" '
    .releases[] | select(.runtime.version == $v) | .runtime.files[]
    | select(.name == "dotnet-runtime-linux-x64.tar.gz") | "\(.url) \(.hash)"' 2>/dev/null | head -n 1) || true
  if ! [[ "$hash" =~ ^[0-9a-f]{128}$ ]] || [[ "$url" != https://* ]]; then
    log "No .NET $latest Linux x64 runtime in the release list."
    [ -n "$current" ]
    return
  fi
  log "Installing .NET runtime $latest (installed: ${current:-none})..."
  tmp="$DOTNET_BASE/.install.$$"
  rm -rf "$DOTNET_BASE"/.install.* "$DOTNET_BASE"/.old.*
  mkdir -p "$tmp/rt"
  if ! curl -fsSL --max-time 900 --retry 3 -o "$tmp/rt.tar.gz" "$url"; then
    rm -rf "$tmp"
    log "Download of .NET $latest failed."
    [ -n "$current" ]
    return
  fi
  if [ "$(sha512sum "$tmp/rt.tar.gz" | cut -d' ' -f1)" != "$hash" ]; then
    rm -rf "$tmp"
    log "Checksum mismatch for .NET $latest."
    [ -n "$current" ]
    return
  fi
  if ! tar -xzf "$tmp/rt.tar.gz" -C "$tmp/rt" || [ ! -x "$tmp/rt/dotnet" ]; then
    rm -rf "$tmp"
    log "Unpacking .NET $latest failed."
    [ -n "$current" ]
    return
  fi
  [ -d "$dir" ] && mv "$dir" "$DOTNET_BASE/.old.$$"
  mv "$tmp/rt" "$dir"
  rm -rf "$tmp" "$DOTNET_BASE/.old.$$"
  log ".NET runtime $latest installed (sha512 OK)"
}

mkdir -p "$DOTNET_BASE"
CURRENT=$(installed_version)

LIST=$(curl -fsS --max-time 30 "$API" 2>/dev/null) || LIST=""
# Stable versions that have a Linux server archive with an md5, newest first.
VERSIONS=$(printf '%s' "$LIST" | jq -r 'to_entries[] | select(.value.linuxserver.md5 != null) | .key' 2>/dev/null |
  grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -rV) || VERSIONS=""

WORLD_VERSION=""
[ -f "$WORLD_VERSION_FILE" ] && WORLD_VERSION=$(tr -dc '0-9.' <"$WORLD_VERSION_FILE")

# newest_in <X.Y>: newest stable of that line.
newest_in() { printf '%s\n' "$VERSIONS" | grep -E "^${1//./\\.}\.[0-9]+$" | head -n 1; }

if [ -z "$VERSIONS" ]; then
  if [ -n "$CURRENT" ]; then
    # Still make sure the runtime the installed build needs is there.
    ensure_dotnet "$(dotnet_channel "$GAME")" || true
  fi
  keep_installed "Could not read the stable version list from $API."
fi

NEWEST=$(printf '%s\n' "$VERSIONS" | head -n 1)
case "$REQUEST" in
stable | "")
  if [ -n "$WORLD_VERSION" ]; then
    LINE=$(echo "$WORLD_VERSION" | cut -d. -f1-2)
    TARGET=$(newest_in "$LINE")
    [ -n "$TARGET" ] || TARGET="$WORLD_VERSION"
    if [ "$NEWEST" != "$TARGET" ] && version_lt "$TARGET" "$NEWEST"; then
      log "Vintage Story $NEWEST is out. This world stays on the $LINE line: a new version changes the"
      log "world for good. Set the Vintage Story version to latest (or $(echo "$NEWEST" | cut -d. -f1-2)) to move it."
    fi
  else
    TARGET="$NEWEST"
  fi
  log "Stable Vintage Story version for this server: $TARGET"
  ;;
latest)
  TARGET="$NEWEST"
  log "Newest stable Vintage Story version: $TARGET"
  ;;
*)
  if [[ "$REQUEST" =~ ^[0-9]+\.[0-9]+$ ]]; then
    TARGET=$(newest_in "$REQUEST")
    [ -n "$TARGET" ] || keep_installed "No stable Vintage Story $REQUEST.x release in $API."
    log "Newest stable Vintage Story $REQUEST release: $TARGET"
  elif [[ "$REQUEST" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf '%s\n' "$VERSIONS" | grep -qxF "$REQUEST" ||
      keep_installed "Vintage Story $REQUEST is not a stable release in $API."
    TARGET="$REQUEST"
    log "Pinned Vintage Story version: $TARGET"
  else
    keep_installed "Invalid VINTAGESTORY_VERSION '$REQUEST' (use stable, latest, X.Y or X.Y.Z)."
  fi
  ;;
esac

if [ -n "$WORLD_VERSION" ] && version_lt "$TARGET" "$WORLD_VERSION"; then
  keep_installed "Refusing Vintage Story $TARGET: the world was last run by $WORLD_VERSION, and an older version must not open it. Set the version to stable, latest or $WORLD_VERSION or newer."
fi

if [ "$CURRENT" == "$TARGET" ]; then
  ensure_dotnet "$(dotnet_channel "$GAME")" || true
  log "Vintage Story $CURRENT is installed and current."
  exit 0
fi

ENTRY=$(printf '%s' "$LIST" | jq -c --arg v "$TARGET" '.[$v].linuxserver')
EXPECTED=$(printf '%s' "$ENTRY" | jq -r '.md5 // empty')
URL=$(printf '%s' "$ENTRY" | jq -r '.urls.cdn // empty')
FILE=$(printf '%s' "$ENTRY" | jq -r '.filename // empty')
if ! [[ "$EXPECTED" =~ ^[0-9a-f]{32}$ ]] || [[ "$URL" != https://* ]] || [ "$FILE" != "vs_server_linux-x64_${TARGET}.tar.gz" ]; then
  keep_installed "No Linux server archive with an md5 for Vintage Story $TARGET in $API."
fi

log "Installing Vintage Story $TARGET (installed: ${CURRENT:-none})..."
TMP="/game/.vintagestory-install.$$"
rm -rf /game/.vintagestory-install.* /game/.vintagestory-old
mkdir -p "$TMP/vs"
trap 'rm -rf "$TMP"' EXIT

if ! curl -fsSL --max-time 900 --retry 3 -o "$TMP/$FILE" "$URL"; then
  keep_installed "Download of Vintage Story $TARGET failed."
fi
ACTUAL=$(md5sum "$TMP/$FILE" | cut -d' ' -f1)
if [ "$ACTUAL" != "$EXPECTED" ]; then
  keep_installed "Checksum mismatch for Vintage Story $TARGET (expected md5 $EXPECTED, got $ACTUAL)."
fi
log "Checksum OK (md5 $ACTUAL)"

if ! tar -xzf "$TMP/$FILE" -C "$TMP/vs"; then
  keep_installed "Unpacking Vintage Story $TARGET failed."
fi
rm -f "$TMP/$FILE"

CHANNEL=$(dotnet_channel "$TMP/vs")
if [ -z "$CHANNEL" ]; then
  keep_installed "Vintage Story $TARGET names no .NET runtime in VintagestoryServer.runtimeconfig.json."
fi
if ! ensure_dotnet "$CHANNEL"; then
  keep_installed "The .NET $CHANNEL runtime Vintage Story $TARGET needs could not be installed."
fi

NEW_VERSION=$(build_version "$TMP/vs")
if [ "$NEW_VERSION" != "$TARGET" ]; then
  keep_installed "The unpacked build reports version '${NEW_VERSION:-none}', not $TARGET."
fi

# Swap in the checked build. Two renames on one filesystem: the old install stays whole
# until the new one is in place.
if [ -d "$GAME" ]; then
  mv "$GAME" /game/.vintagestory-old
fi
mv "$TMP/vs" "$GAME"
rm -rf /game/.vintagestory-old

log "Vintage Story $TARGET installed successfully (.NET $CHANNEL)"
