# shellcheck shell=bash
# Files a complete Left 4 Dead server install must have (relative to /game),
# besides the generic SRCDS checks: the base content, every campaign's first
# map (The Sacrifice ships in left4dead_dlc3) and the mission files start.sh reads.
L4D_REQUIRED="left4dead/pak01_dir.vpk left4dead_dlc3/pak01_dir.vpk
left4dead/maps/l4d_hospital01_apartment.bsp left4dead/maps/l4d_garage01_alleys.bsp
left4dead/maps/l4d_smalltown01_caves.bsp left4dead/maps/l4d_airport01_greenhouse.bsp
left4dead/maps/l4d_farm01_hilltop.bsp left4dead/maps/l4d_sv_lighthouse.bsp
left4dead_dlc3/maps/l4d_river01_docks.bsp
left4dead/missions/hospital.txt left4dead_dlc3/missions/river.txt"
