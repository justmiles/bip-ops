#!/bin/bash
set -e

# Day of Defeat dedicated server (HLDS, GoldSrc, native 32-bit Linux).
# Settings come from dod_downloads/bipops.cfg (DOD_* env vars, rendered by
# configure-game); passwords are never on the command line.
exec /gameservers/_hlds/hlds-start.sh dod \
  "${DOD_PORT:-27015}" "${DOD_MAP:-dod_anzio}" "${DOD_MAXPLAYERS:-32}"
