#!/bin/sh
# Container entrypoint: hand the game's stop grace to bip-ops, then start s6.
#
# bip-ops.sh stops the game itself on `docker stop` (S6_CMD_RECEIVE_SIGNALS=1),
# waits up to BIPOPS_STOP_GRACETIME ms for it to exit, and only then takes the
# stop backup. Game configs set that wait as S6_KILL_GRACETIME (it used to be
# s6's own wait), so it moves here. By the time s6 shuts down every game process
# has exited, and s6's grace is a fixed sleep, so it is kept short.
export BIPOPS_STOP_GRACETIME="${BIPOPS_STOP_GRACETIME:-${S6_KILL_GRACETIME:-10000}}"
export S6_KILL_GRACETIME="${BIPOPS_S6_KILL_GRACETIME:-1000}"
exec /init "$@"
