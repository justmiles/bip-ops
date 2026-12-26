#!/bin/bash
set -e

# Counter-Strike 1.6 dedicated server (HLDS, GoldSrc, native 32-bit Linux).
# Settings come from cstrike_downloads/bipops.cfg (CS16_* env vars, rendered by
# configure-game); passwords are never on the command line.
exec /gameservers/_hlds/hlds-start.sh cstrike \
  "${CS16_PORT:-27015}" "${CS16_MAP:-de_dust2}" "${CS16_MAXPLAYERS:-16}"
