#!/bin/bash
# Games BipOps offers on Luanti, shared by install.sh and start.sh (sourced).
#
# key            ContentDB package       folder in games/   gameid (world.mt)
# voxelibre      Wuzzy/mineclone2        mineclone2         mineclone2
# mineclonia     ryvnf/mineclonia        mineclonia         mineclonia
# minetest_game  Luanti/minetest_game    minetest_game      minetest
#
# All three are free software: code GPL-3.0-or-later (VoxeLibre, Mineclonia) or
# LGPL-2.1-or-later (Minetest Game), media CC BY-SA 4.0 / 3.0 (a few CC BY 3.0 icons). None
# has a non-commercial term. See README.md.

# shellcheck disable=SC2034 # used by the scripts that source this file
LUANTI_GAMES_DIR=/game/luanti/games

# game_info <key or gameid>: prints "<key> <package> <folder> <gameid>", or nothing.
game_info() {
  case "${1,,}" in
  voxelibre | mineclone2) echo "voxelibre Wuzzy/mineclone2 mineclone2 mineclone2" ;;
  mineclonia) echo "mineclonia ryvnf/mineclonia mineclonia mineclonia" ;;
  minetest_game | minetest | mtg) echo "minetest_game Luanti/minetest_game minetest_game minetest" ;;
  esac
}

# world_gameid <world dir>: the gameid a world was made with (world.mt), or nothing.
world_gameid() {
  sed -n 's/^[[:space:]]*gameid[[:space:]]*=[[:space:]]*\([A-Za-z0-9_]*\)[[:space:]]*$/\1/p' "$1/world.mt" 2>/dev/null | tail -n 1
}

# engine_version: the Luanti server's own version (e.g. 5.18.1).
engine_version() {
  /opt/luanti/bin/luantiserver --version 2>/dev/null | sed -n 's/^Luanti \([0-9]*\.[0-9]*\.[0-9]*\).*/\1/p' | head -n 1
}
