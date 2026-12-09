#!/bin/bash
# Stop all processes of the bipops user (the game, wine). bip-ops.sh relaunches it.
pkill -TERM -u bipops || exit 0
for _ in $(seq 1 60); do
  pgrep -u bipops >/dev/null || exit 0
  sleep 1
done
pkill -KILL -u bipops || true
