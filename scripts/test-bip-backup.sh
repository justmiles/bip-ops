#!/bin/bash
# Test bip-backup (rsnapshot sync_first) inside the image, as root:
#   c=$(docker create --entrypoint bash <image> /t.sh)
#   docker cp scripts/test-bip-backup.sh $c:/t.sh && docker start -a $c; docker rm $c
# Checks that a backup cut off during its sync leaves every snapshot intact and
# restorable, and that the next backup completes.
set -u
export PATH=/command:$PATH
fail() { echo "FAIL: $*"; exit 1; }
W=/game/w
mkdir -p $W /backups/snapshots
for i in $(seq 1 10); do head -c 100M /dev/urandom > $W/f$i; done
echo v1 > $W/save.txt
chown -R bipops:bipops /game /backups
sed -e 's#{{getenv "BIPOPS_BACKUP_RETENTION_[A-Z]*" "3"}}#3#' -e 's#{{getenv "BIPOPS_GAMESERVER"}}#test#' \
  -e "s#{{getenv \"BIPOPS_BACKUP_DIRECTORY\"}}#$W#" -e 's#{{if.*{{end}}##' \
  /etc/s6-overlay/s6-rc.d/configure-game/conf.d/rsnapshot.conf > /etc/rsnapshot.conf
bk() { s6-setuidgid bipops bip-backup >/dev/null 2>&1; }
snap() { cat /backups/snapshots/$1$W/save.txt; }

bk || fail "first backup"
echo v2 > $W/save.txt; bk || fail "second backup"
[ "$(snap latest.0)" = v2 ] && [ "$(snap latest.1)" = v1 ] || fail "rotation"

# A sync with 1 GB to copy, cut after 1 s.
echo v3 > $W/save.txt
for i in $(seq 1 10); do head -c 100M /dev/urandom > $W/f$i; done
s6-setuidgid bipops bip-backup >/dev/null 2>&1 & p=$!
sleep 1; kill -TERM $p; wait $p; rc=$?
[ $rc -eq 1 ] || fail "cut backup exit $rc (want 1)"
pgrep -x rsync >/dev/null && fail "rsync still running after the cut"
[ "$(snap latest.0)" = v2 ] && [ "$(snap latest.1)" = v1 ] || fail "cut backup changed the snapshots"
[ ! -e /backups/snapshots/latest.2 ] || fail "cut backup rotated"

echo v4 > $W/save.txt
BIPOPS_STOP_CMD=true BIPOPS_BACKUP_DIRECTORY=$W bip-restore latest.0 >/dev/null || fail "restore after cut"
[ "$(cat $W/save.txt)" = v2 ] || fail "restore after cut restored the wrong state"

echo v5 > $W/save.txt; bk || fail "backup after cut"
[ "$(snap latest.0)" = v5 ] && [ "$(snap latest.1)" = v2 ] || fail "backup after cut"
cmp -s /backups/snapshots/latest.0$W/f3 $W/f3 || fail "backup after cut is incomplete"

# One at a time: a second backup while one holds the lock exits 75.
# (root cannot open bipops' lock file in sticky /tmp, so hold it as bipops.)
s6-setuidgid bipops flock /tmp/bip-backup.lock sleep 5 & sleep 1
s6-setuidgid bipops bip-backup >/dev/null 2>&1; rc=$?
wait
[ $rc -eq 75 ] || fail "concurrent backup exit $rc (want 75)"
echo PASS
