#!/command/with-contenv bash

if [ -z "${BIPOPS_GAMESERVER+x}" ]; then
  echo "BIPOPS_GAMESERVER is not set" && exit 1
fi

if [ ! -d "/gameservers/$BIPOPS_GAMESERVER" ]; then
  echo "BIPOPS_GAMESERVER $BIPOPS_GAMESERVER is not supported" && exit 1
fi

echo "Launching Game Server: $BIPOPS_GAMESERVER"

function shutdownhook() {
  echo "Shutting down..."

  if [ -f "/gameservers/$BIPOPS_GAMESERVER/shutdown.sh" ]; then
    s6-setuidgid bipops /gameservers/$BIPOPS_GAMESERVER/shutdown.sh
  fi

}

trap shutdownhook EXIT

if [ ! -f "/gameservers/$BIPOPS_GAMESERVER/start.sh" ]; then
  echo "$BIPOPS_GAMESERVER/start.sh not found!"
  exit 1
fi

USEX=$(yq '.usex' "/gameservers/$BIPOPS_GAMESERVER/.bip-ops.yaml")

if [ "$USEX" == "true" ]; then
  # Wait 30 seconds for X socket
  for i in {1..30}; do
    if xset q >/dev/null 2>&1; then
        echo "X display $DISPLAY is ready"
        break
    fi
  sleep 1
  done

  if ! xset q >/dev/null 2>&1; then
    echo "X display $DISPLAY failed to come up in time"
    exit 1
  fi

fi

run_game() {
  if [ -f "/gameservers/$BIPOPS_GAMESERVER/devbox.json" ]; then
    cd /gameservers/$BIPOPS_GAMESERVER
    # devbox runs as root (it owns the nix store); the game does not.
    devbox run -- env USER=bipops HOME=/home/bipops s6-setuidgid bipops \
      /gameservers/$BIPOPS_GAMESERVER/start.sh 2>&1 | s6-log -bp n3 1 /var/log/gameserver
  else
    USER=bipops HOME=/home/bipops s6-setuidgid bipops \
      /gameservers/$BIPOPS_GAMESERVER/start.sh 2>&1 | s6-log -bp n3 1 /var/log/gameserver
  fi
}

# The management API restores backups by stopping the game while the
# maintenance flag exists; relaunch it once the flag is cleared.
MAINT_FLAG="${BIPOPS_MAINTENANCE_FLAG:-/run/bipops-maintenance}"
# bip-restore also leaves this marker before it stops the game. A small restore
# can clear MAINT_FLAG before run_game returns (the log pipeline is still
# draining), so the marker is what tells this loop the stop was not a real exit.
RELAUNCH_FLAG="${BIPOPS_RELAUNCH_FLAG:-/run/bipops-relaunch}"
rm -f "$RELAUNCH_FLAG"

# svc-metrics reports "updating" until this exists, then "starting".
touch "${BIPOPS_GAME_STARTED_FLAG:-/run/bipops-game-started}"
while true; do
  run_game
  if [ -f "$MAINT_FLAG" ] || [ -f "$RELAUNCH_FLAG" ]; then
    echo "Game stopped for maintenance, waiting..."
    while [ -f "$MAINT_FLAG" ]; do sleep 1; done
    rm -f "$RELAUNCH_FLAG"
    echo "Maintenance finished, restarting game"
    continue
  fi
  break
done
