#!/bin/bash
set -e

# Team Fortress Classic dedicated server (HLDS, GoldSrc, native 32-bit Linux).
# Settings come from tfc_downloads/bipops.cfg (TFC_* env vars, rendered by
# configure-game); passwords are never on the command line.
exec /gameservers/_hlds/hlds-start.sh tfc \
  "${TFC_PORT:-27015}" "${TFC_MAP:-2fort}" "${TFC_MAXPLAYERS:-32}"
