#!/bin/bash
set -e

# HumanitZ dedicated server launch script
# The server files are installed by SteamCMD into /game (App ID 2728330, beta branch "linuxbranch")
# Config is rendered to /game/HumanitZServer/GameServerSettings.ini by gomplate before this runs
# Ports: 7777/UDP (game), 27015/UDP (query), 8888/TCP (RCON)

cd /game

INI=/game/HumanitZServer/GameServerSettings.ini
# Stop budget (ms). The whole save-and-exit must fit in BIPOPS_STOP_GRACETIME
# (the game's S6_KILL_GRACETIME, default 10000), after which bip-stop-game KILLs.
GRACE_MS="${BIPOPS_STOP_GRACETIME:-10000}"

# Remote console. The stop saves through it, and svc-metrics reads the player
# count through it. HumanitZ does not open it with an empty password ("Failed to
# create RCON password is empty"), and the catalog leaves HUMANITZ_RCON_PASS
# empty, so make a random password at each launch when none is set. svc-metrics
# (a separate root service) reads it from RCON_SECRET_FILE (see .bip-ops.yaml).
RCON_SECRET_FILE=/home/bipops/.bipops-rcon-secret
RCON_ON=false
if [ "${HUMANITZ_RCON_ENABLED:-true}" = "true" ]; then
  RCON_ON=true
  if [ -z "${HUMANITZ_RCON_PASS:-}" ]; then
    RCON_SECRET="$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    sed -i -E "s/^RCONPass=.*/RCONPass=\"${RCON_SECRET}\"/" "$INI"
    echo "RCON: no password set, using a random one for this launch"
  else
    RCON_SECRET="$HUMANITZ_RCON_PASS"
  fi
  (umask 077; printf '%s\n' "$RCON_SECRET" > "$RCON_SECRET_FILE")
  unset RCON_SECRET
else
  rm -f "$RCON_SECRET_FILE"
  echo "RCON is off (HUMANITZ_RCON_ENABLED=${HUMANITZ_RCON_ENABLED}): a stop cannot save, only autosaves are kept"
fi

# The server does not save on SIGTERM: it exits at once and loses everything
# since the last autosave (SaveIntervalSec, 300 s by default). Unreal installs
# its own SIGTERM handler, so an inherited "ignore" does not survive exec.
# s6 and bip-stop-game SIGTERM every bipops process, so start the server with
# TERM/INT *blocked* (the signal stays pending) and let this script save over
# RCON and then send SIGHUP, which Unreal handles as a graceful exit.
# The RCON command is "save" (it answers "Game saved!" once the files are
# written); "SaveGame" is only the in-game chat command and does nothing here.
SERVER_PID=""
now_ms() { echo $(( $(date +%s) * 1000 )); }
stop_server() {
  trap '' TERM INT
  local start deadline save_s
  start=$(now_ms)
  deadline=$(( start + GRACE_MS - 1500 ))
  if [ "$RCON_ON" = "true" ] && [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    # Leave ~4 s of the grace for the exit after the save.
    save_s=$(( (GRACE_MS - 4000) / 1000 ))
    [ "$save_s" -ge 2 ] || save_s=2
    echo "Saving world before stop (up to ${save_s}s)..."
    if reply="$(timeout "$save_s" svc-metrics rcon save 2>&1)"; then
      echo "RCON save: ${reply}"
    else
      echo "RCON save failed or timed out: ${reply:-no reply}"
    fi
  fi
  [ -n "$SERVER_PID" ] || exit 0
  kill -HUP "$SERVER_PID" 2>/dev/null || true
  while kill -0 "$SERVER_PID" 2>/dev/null; do
    if [ "$(now_ms)" -ge "$deadline" ]; then
      echo "HumanitZ still running after SIGHUP, killing"
      kill -KILL "$SERVER_PID" 2>/dev/null || true
      break
    fi
    sleep 0.2
  done
  exit 0
}
trap stop_server TERM INT

BIN=/game/HumanitZServer/Binaries/Linux/HumanitZServer-Linux-Shipping
chmod +x "$BIN"
echo "Starting HumanitZ Dedicated Server..."
# Run the binary directly rather than the stock HumanitZServer.sh: that /bin/sh
# wrapper keeps the server as its child, so SERVER_PID would be the wrapper and
# the SIGHUP above would not reach the server.
echo "+ $BIN HumanitZServer"
perl -MPOSIX -e 'sigprocmask(SIG_BLOCK, POSIX::SigSet->new(SIGTERM, SIGINT)) or die "sigprocmask: $!"; exec @ARGV or die "exec: $!"' \
  "$BIN" HumanitZServer &
SERVER_PID=$!
wait "$SERVER_PID" || exit $?
