# shellcheck shell=bash
# Shared HLDS helpers, sourced by hlds-install.sh and hlds-start.sh. Needs $MOD.
HLDS_APP=90
HLDS_MANIFEST=/game/steamapps/appmanifest_${HLDS_APP}.acf

# Prints the first problem with the install, or nothing when it is complete:
# engine, valve and mod folders, the mod's game library, its maps, and an app
# manifest with SharedDepots (partial app 90 downloads lack it) for this mod.
hlds_install_problem() {
  local f lib maps fb
  for f in hlds_linux engine_i486.so filesystem_stdio.so valve/liblist.gam "$MOD/liblist.gam"; do
    [ -s "/game/$f" ] || { echo "missing /game/$f"; return; }
  done
  lib=$(sed -n -E 's/^gamedll_linux[[:space:]]+"([^"]+)".*/\1/p' "/game/$MOD/liblist.gam" | head -n1)
  [ -n "$lib" ] || { echo "no gamedll_linux in /game/$MOD/liblist.gam"; return; }
  [ -s "/game/$MOD/$lib" ] || { echo "missing game library /game/$MOD/$lib"; return; }
  maps=$(find "/game/$MOD/maps" -maxdepth 1 -name '*.bsp' 2>/dev/null | wc -l)
  [ "$maps" -gt 0 ] || { echo "no maps in /game/$MOD/maps"; return; }
  # A mod that builds on another one (Condition Zero: fallback_dir "cstrike") needs
  # that folder too: the engine loads its models, sounds and maps from there.
  fb=$(hlds_fallback_dir)
  if [ -n "$fb" ]; then
    [ -s "/game/$fb/liblist.gam" ] || { echo "missing /game/$fb/liblist.gam (fallback_dir of $MOD)"; return; }
    maps=$(find "/game/$fb/maps" -maxdepth 1 -name "*.bsp" 2>/dev/null | wc -l)
    [ "$maps" -gt 0 ] || { echo "no maps in /game/$fb/maps (fallback_dir of $MOD)"; return; }
  fi
  [ -f "$HLDS_MANIFEST" ] || { echo "missing $HLDS_MANIFEST"; return; }
  grep -q '"SharedDepots"' "$HLDS_MANIFEST" || { echo "$HLDS_MANIFEST has no SharedDepots (partial download)"; return; }
  grep -Eq "\"mod\"[[:space:]]+\"$MOD\"" "$HLDS_MANIFEST" || { echo "$HLDS_MANIFEST is not configured for mod $MOD"; return; }
}

# Prints the mod's fallback_dir from liblist.gam (Condition Zero: cstrike), or nothing.
hlds_fallback_dir() {
  sed -n -E 's/^fallback_dir[[:space:]]+"([^"]+)".*/\1/p' "/game/$MOD/liblist.gam" 2>/dev/null | head -n1
}

# True when map $1 exists in the mod, its _downloads folder or its fallback_dir.
hlds_map_exists() {
  local m="$1" fb
  [ -n "$m" ] || return 1
  [ -f "/game/$MOD/maps/$m.bsp" ] || [ -f "/game/${MOD}_downloads/maps/$m.bsp" ] && return 0
  fb=$(hlds_fallback_dir)
  [ -n "$fb" ] && [ -f "/game/$fb/maps/$m.bsp" ]
}

# Every HLDS game's first map change loads the FIRST map of the mapcycle, whatever
# the current map, so a server started on that map would play it twice. Rewrites
# mapcycle file $1 to begin after start map $2 (no change when $2 is not in it or
# is already last). configure-game renders the file again on every start.
hlds_rotate_mapcycle() {
  local cycle="$1" map="$2" i
  local -a maps
  [ -f "$cycle" ] && [ -n "$map" ] || return 0
  mapfile -t maps < <(tr -d '\r' <"$cycle" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g; /^$/d')
  [ "${#maps[@]}" -gt 1 ] || return 0
  for i in "${!maps[@]}"; do
    if [ "${maps[$i]}" == "$map" ]; then
      printf '%s\n' "${maps[@]:$((i + 1))}" "${maps[@]:0:$((i + 1))}" | sed '/^$/d' >"$cycle"
      return 0
    fi
  done
}
