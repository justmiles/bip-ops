#!/bin/bash
set -e

# Shared launcher for the SCS Software truck simulator dedicated servers
# (American Truck Simulator, Euro Truck Simulator 2). Both are the same native
# Linux server with a different Steam app, binary and home folder name.
#
# Usage: scs-server.sh <binary> <home folder name> <data dir> <env prefix> <default packages dir>
#   binary               server binary, relative to /game (bin/linux_x64/amtrucks_server)
#   home folder name     folder the server creates under XDG_DATA_HOME ("American Truck Simulator")
#   data dir             real home directory on the game volume (/game/ats-data); backupdir
#   env prefix           settings prefix (ATS): reads <prefix>_SERVER_PACKAGES_URL and
#                        <prefix>_LOGON_TOKEN / <prefix>_PASSWORD (masked in the log)
#   default packages dir server_packages.sii/.dat seeded when the data dir has none
#
# server_config.sii is rendered into the data dir by configure-game before this runs.

BINARY="$1"
HOME_NAME="$2"
DATA_DIR="$3"
PREFIX="$4"
DEFAULT_PACKAGES="$5"

PACKAGES_URL_VAR="${PREFIX}_SERVER_PACKAGES_URL"
TOKEN_VAR="${PREFIX}_LOGON_TOKEN"
PASSWORD_VAR="${PREFIX}_PASSWORD"
PACKAGES_URL="${!PACKAGES_URL_VAR}"
TOKEN="${!TOKEN_VAR}"
PASSWORD="${!PASSWORD_VAR}"

cd /game
mkdir -p "$DATA_DIR"

# The server ignores -homedir on Linux and always uses
# "$XDG_DATA_HOME/<home folder name>". That name has spaces, which break
# rsnapshot, so point it at a space-free data dir with a symlink.
XDG_DIR=/game/.scs-xdg
mkdir -p "$XDG_DIR"
if [ ! -L "$XDG_DIR/$HOME_NAME" ]; then
  rm -rf "${XDG_DIR:?}/$HOME_NAME"
  ln -s "$DATA_DIR" "$XDG_DIR/$HOME_NAME"
fi
export XDG_DATA_HOME="$XDG_DIR"

# Map files (server_packages.sii + server_packages.dat) choose the map, DLC and
# mods. They can only be exported from a full game client. Order of precedence:
#   1. <prefix>_SERVER_PACKAGES_URL: a .zip or .tar.gz holding both files,
#      downloaded once per URL ("default" puts the bundled files back);
#   2. files already in the data dir (an earlier download or a restored backup);
#   3. the bundled default (base map plus the free DLC).
MARKER="$DATA_DIR/.bipops-server-packages-url"
install_packages_from() {
  cp "$1/server_packages.sii" "$1/server_packages.dat" "$DATA_DIR/"
}
if [ "$PACKAGES_URL" = "default" ]; then
  if [ "$(cat "$MARKER" 2>/dev/null)" != "default" ]; then
    echo "Restoring the bundled server_packages files"
    install_packages_from "$DEFAULT_PACKAGES"
    echo "default" >"$MARKER"
  fi
elif [ -n "$PACKAGES_URL" ] && [ "$(cat "$MARKER" 2>/dev/null)" != "$PACKAGES_URL" ]; then
  echo "Downloading server_packages files from ${PACKAGES_URL%%\?*}"
  TMP=$(mktemp -d)
  if curl -fsSL --max-filesize 104857600 --max-time 300 -o "$TMP/pkg" "$PACKAGES_URL" &&
    mkdir "$TMP/x" &&
    { unzip -qq -j -o "$TMP/pkg" '*server_packages.sii' '*server_packages.dat' -d "$TMP/x" 2>/dev/null ||
      tar -xzf "$TMP/pkg" -C "$TMP/x" --wildcards --no-anchored --transform='s,.*/,,' \
        'server_packages.sii' 'server_packages.dat' 2>/dev/null; } &&
    [ -s "$TMP/x/server_packages.sii" ] && [ -s "$TMP/x/server_packages.dat" ]; then
    install_packages_from "$TMP/x"
    printf '%s\n' "$PACKAGES_URL" >"$MARKER"
    echo "Installed server_packages files from the download"
  else
    echo "ERROR: could not get server_packages.sii and server_packages.dat from ${PACKAGES_URL%%\?*}; keeping the current files" >&2
  fi
  rm -rf "$TMP"
fi
if [ ! -s "$DATA_DIR/server_packages.sii" ] || [ ! -s "$DATA_DIR/server_packages.dat" ]; then
  echo "Seeding the bundled server_packages files"
  install_packages_from "$DEFAULT_PACKAGES"
fi

# steamclient.so ships next to the game files; without it Steam init fails.
export LD_LIBRARY_PATH="/game/linux64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
chmod +x "/game/$BINARY"

# The server block-buffers stdout when it is not a terminal, so follow its own
# log file instead (it is rewritten on every start). Drop the hundreds of
# harmless data warnings it prints while loading (missing cargo icons, dangling
# prefab pointers, the cvar dump, pack mounts) and mask secrets.
LOG_FILE="$DATA_DIR/server.log.txt"

mask_args=()
for secret in "$TOKEN" "$PASSWORD"; do
  [ -n "$secret" ] || continue
  esc=$(printf '%s' "$secret" | sed 's/[][\/.^$*]/\\&/g')
  mask_args+=(-e "s/$esc/********/g")
done
[ ${#mask_args[@]} -gt 0 ] || mask_args=(-e '')

SERVER_PID=""
TAIL_PID=""
STOPPING=false
stop_server() {
  STOPPING=true
  [ -n "$SERVER_PID" ] && kill -TERM "$SERVER_PID" 2>/dev/null || true
}
# The server exits cleanly on SIGTERM. There is no world to save.
trap stop_server TERM INT

run_server() {
  rm -f "$LOG_FILE"
  echo "Starting $HOME_NAME dedicated server"
  "/game/$BINARY" -nosingle >/dev/null 2>&1 &
  SERVER_PID=$!
  (
    trap '' TERM INT
    tail -n +1 -F --pid="$SERVER_PID" "$LOG_FILE" 2>/dev/null |
      grep --line-buffered -v -E \
        "Missing default icon|dangling pointer|\[unit\] File '| : uset |\[hashfs\]|\[fs\] device|\[cpu\] (logical_id|package_id|core_id|thread_id|core_type|freq)" |
      sed -u "${mask_args[@]}"
  ) &
  TAIL_PID=$!
  status=0
  wait "$SERVER_PID" || status=$?
  # A trapped signal interrupts the first wait; wait again for the real exit.
  if kill -0 "$SERVER_PID" 2>/dev/null; then wait "$SERVER_PID" || status=$?; fi
  sleep 1
  kill "$TAIL_PID" 2>/dev/null || true
  return 0
}

run_server
# A wrong or revoked logon token makes the server quit at start
# ("Steam log on failed - code 8"). Run anonymously instead of crash-looping:
# the session works, it just gets a new search id on every start.
if ! $STOPPING && [ -n "$TOKEN" ] && grep -q 'Steam log on failed' "$LOG_FILE" 2>/dev/null; then
  echo "ERROR: Steam rejected the server logon token. Starting without it; check the token (make it for the game's Steam app id, not the dedicated server's)." >&2
  sed -i 's/^\( *server_logon_token:\).*/\1 ""/' "$DATA_DIR/server_config.sii"
  run_server
fi
exit "$status"
