#!/command/with-contenv bash
set -e

# A flag left over from an earlier boot would skip the "updating" phase.
rm -f "${BIPOPS_GAME_STARTED_FLAG:-/run/bipops-game-started}"

# Set bipops UID/GID
[ ! -z "${BIPOPS_UID}" ] && usermod -u $BIPOPS_UID bipops > /dev/null
[ ! -z "${BIPOPS_GID}" ] && groupmod -g $BIPOPS_GID bipops > /dev/null

mkdir -p /game /backups /config

chown -R bipops:bipops /game /backups /config /gameservers