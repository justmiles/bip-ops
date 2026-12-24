#!/bin/bash
set -e

# Euro Truck Simulator 2 dedicated server (native Linux).
# Steam app 1948160 (anonymous SteamCMD); the game itself is app 227300.
#   27015 TCP/UDP - connection_dedicated_port (ETS2_PORT); advertised in A2S
#   27016 TCP/UDP - query_dedicated_port (ETS2_QUERY_PORT); answers A2S
# Settings: /game/ets2-data/server_config.sii, rendered from config/server_config.sii.
# Map files: /game/ets2-data/server_packages.sii + .dat (see the shared launcher).
# The launcher is shared with American Truck Simulator.

exec /gameservers/americantrucksimulator/scs-server.sh \
  bin/linux_x64/eurotrucks2_server \
  "Euro Truck Simulator 2" \
  /game/ets2-data \
  ETS2 \
  /gameservers/eurotrucksimulator2/server_packages
