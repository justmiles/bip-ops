#!/bin/bash
# bip-stop-game [grace_ms]
#
# Stop the game: TERM (then CONT) every process of the bipops user except the
# supervised services (ofelia, X, svc-metrics) and running backups, wait until
# they have all exited, and KILL whatever is left after grace_ms (default 60000).
# Returns as soon as the game is gone. bip-ops.sh relaunches it unless the
# container is stopping.
set -u

GRACE_MS="${1:-60000}"
GAME_USER="${BIPOPS_GAME_USER:-bipops}"

now_ms() { date +%s%3N; }

# game_pids: processes of GAME_USER that are not under s6-supervise of a service
# that must outlive the game, and not under a running bip-backup.
game_pids() {
  ps -e -o pid=,ppid=,user=,args= | awk -v u="$GAME_USER" '
    {
      pid = $1; parent[pid] = $2; user[pid] = $3
      $1 = ""; $2 = ""; $3 = ""; a = $0; sub(/^ +/, "", a)
      if (a ~ /^s6-supervise (svc-ofelia|svc-x11|svc-metrics)$/ || a ~ /bip-backup/) keep[pid] = 1
    }
    END {
      for (p in user) {
        if (user[p] != u) continue
        q = p; mine = 1
        for (n = 0; n < 64 && (q in parent) && q > 1; n++) {
          if (q in keep) { mine = 0; break }
          q = parent[q]
        }
        if (mine) print p
      }
    }'
}

pids="$(game_pids)"
[ -n "$pids" ] || exit 0
# shellcheck disable=SC2086
kill -TERM $pids 2>/dev/null
# shellcheck disable=SC2086
kill -CONT $pids 2>/dev/null

deadline=$(( $(now_ms) + GRACE_MS ))
while [ "$(now_ms)" -lt "$deadline" ]; do
  [ -n "$(game_pids)" ] || exit 0
  sleep 0.2
done

pids="$(game_pids)"
if [ -n "$pids" ]; then
  echo "[bip-stop-game] still running after ${GRACE_MS} ms, killing: ${pids//$'\n'/ }"
  # shellcheck disable=SC2086
  kill -KILL $pids 2>/dev/null
fi
exit 0
