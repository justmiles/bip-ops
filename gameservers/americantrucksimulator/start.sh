#!/bin/bash
set -e

# American Truck Simulator dedicated server (native Linux).
# Steam app 2239530 (anonymous SteamCMD); the game itself is app 270880.
#   27015 TCP/UDP - connection_dedicated_port (ATS_PORT); advertised in A2S
#   27016 TCP/UDP - query_dedicated_port (ATS_QUERY_PORT); answers A2S
# Settings: /game/ats-data/server_config.sii, rendered from config/server_config.sii.
# Map files: /game/ats-data/server_packages.sii + .dat (see scs-server.sh).
# Euro Truck Simulator 2 runs the same launcher with its own arguments.

exec /gameservers/americantrucksimulator/scs-server.sh \
  bin/linux_x64/amtrucks_server \
  "American Truck Simulator" \
  /game/ats-data \
  ATS \
  /gameservers/americantrucksimulator/server_packages
