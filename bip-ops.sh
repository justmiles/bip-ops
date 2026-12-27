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

# A stop can arrive before the game starts (while waiting for X); catch it from
# here on. The stop sequence itself is described further down.
STOP_FLAG="${BIPOPS_STOP_FLAG:-/run/bipops-stopping}"
rm -f "$STOP_FLAG"
now_ms() { date +%s%3N; }
stamp() { date -u +%H:%M:%S.%3N; }
STOP_AT=""
on_stop() {
  if [ -z "$STOP_AT" ]; then
    STOP_AT="$(now_ms)"
    touch "$STOP_FLAG"
    echo "[stop] $(stamp) stop requested"
  fi
}
trap on_stop TERM INT

if [ ! -f "/gameservers/$BIPOPS_GAMESERVER/start.sh" ]; then
  echo "$BIPOPS_GAMESERVER/start.sh not found!"
  exit 1
fi

USEX=$(yq '.usex' "/gameservers/$BIPOPS_GAMESERVER/.bip-ops.yaml")

if [ "$USEX" == "true" ]; then
  # Wait 30 seconds for X socket
  for i in {1..30}; do
    [ -n "$STOP_AT" ] && break
    if xset q >/dev/null 2>&1; then
        echo "X display $DISPLAY is ready"
        break
    fi
  sleep 1
  done

  if [ -z "$STOP_AT" ] && ! xset q >/dev/null 2>&1; then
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

# Stopping the container (JUST-395). s6 forwards docker's TERM here
# (S6_CMD_RECEIVE_SIGNALS=1) instead of taking its services down first, so the
# order is: stop the game and wait for it to exit (its save), then take the stop
# backup with the time that is left, then exit and let s6 shut down. The game's
# wait is BIPOPS_STOP_GRACETIME ms (bip-init takes it from the game's
# S6_KILL_GRACETIME); the whole stop must fit Nomad's kill_timeout
# (BIPOPS_STOP_TIMEOUT s), less BIPOPS_STOP_RESERVE s for s6's own shutdown.
# If time runs out, the backup is cut, never the save: bip-backup leaves the
# existing snapshots untouched when it is cut.
STOP_GRACE_MS="${BIPOPS_STOP_GRACETIME:-10000}"
STOP_TIMEOUT_S="${BIPOPS_STOP_TIMEOUT:-30}"
STOP_RESERVE_S="${BIPOPS_STOP_RESERVE:-4}"

# Run the game in the background so the TERM trap fires while it runs. The
# subshell resets INT/QUIT, which bash ignores for background jobs (a game's stop
# hook may need them).
GAME_PID=""
start_game() {
  ( trap - INT QUIT TERM; run_game ) &
  GAME_PID=$!
}
wait_game() {
  while kill -0 "$GAME_PID" 2>/dev/null; do
    wait "$GAME_PID"
    [ -n "$STOP_AT" ] && return
  done
}

stop_game() {
  echo "[stop] $(stamp) stopping the game (grace ${STOP_GRACE_MS} ms)"
  # No new scheduled backup during the save; cut one that is running (a cut
  # sync leaves the snapshots as they were).
  s6-svc -d /run/service/svc-ofelia 2>/dev/null
  pkill -TERM -x ofelia 2>/dev/null
  pkill -TERM -f '^/bin/bash /usr/bin/bip-backup' 2>/dev/null
  bip-stop-game "$STOP_GRACE_MS"
  # The run_game pipeline (s6-log) exits right after the game.
  local end=$(( $(now_ms) + 2000 ))
  while kill -0 "$GAME_PID" 2>/dev/null && [ "$(now_ms)" -lt "$end" ]; do sleep 0.1; done
  echo "[stop] $(stamp) game exited after $(( $(now_ms) - STOP_AT )) ms"
}

final_backup() {
  if [ -f "$MAINT_FLAG" ]; then
    echo "[stop] restore in progress, no stop backup"
    return
  fi
  # A scheduled backup that was cut is still cleaning up; let it release the lock.
  local end=$(( $(now_ms) + 2000 ))
  while pgrep -f '^/bin/bash /usr/bin/bip-backup' >/dev/null && [ "$(now_ms)" -lt "$end" ]; do sleep 0.1; done

  echo "[stop] $(stamp) stop backup started"
  local t0
  t0="$(now_ms)"
  s6-setuidgid bipops /usr/bin/bip-backup &
  local bpid=$! budget_end="" rc
  while kill -0 "$bpid" 2>/dev/null; do
    if [ -n "$STOP_AT" ] && [ -z "$budget_end" ]; then
      budget_end=$(( STOP_AT + (STOP_TIMEOUT_S - STOP_RESERVE_S) * 1000 ))
    fi
    if [ -n "$budget_end" ] && [ "$(now_ms)" -ge "$budget_end" ]; then
      echo "[stop] $(stamp) out of time, cutting the stop backup"
      kill -TERM "$bpid" 2>/dev/null
      budget_end=$(( budget_end + 3600000 ))
    fi
    sleep 0.1
  done
  wait "$bpid"
  rc=$?
  echo "[stop] $(stamp) stop backup ended (exit $rc) after $(( $(now_ms) - t0 )) ms"
}

# svc-metrics reports "updating" until this exists, then "starting".
touch "${BIPOPS_GAME_STARTED_FLAG:-/run/bipops-game-started}"
while [ -z "$STOP_AT" ]; do
  start_game
  wait_game
  [ -n "$STOP_AT" ] && break
  if [ -f "$MAINT_FLAG" ] || [ -f "$RELAUNCH_FLAG" ]; then
    echo "Game stopped for maintenance, waiting..."
    while [ -f "$MAINT_FLAG" ] && [ -z "$STOP_AT" ]; do sleep 1; done
    rm -f "$RELAUNCH_FLAG"
    [ -n "$STOP_AT" ] && break
    echo "Maintenance finished, restarting game"
    continue
  fi
  break
done

if [ -n "$STOP_AT" ] && [ -n "$GAME_PID" ]; then
  stop_game
fi
final_backup
[ -n "$STOP_AT" ] && echo "[stop] $(stamp) done after $(( $(now_ms) - STOP_AT )) ms"
