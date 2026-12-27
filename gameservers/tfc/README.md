# Team Fortress Classic Server

This directory contains the configuration and scripts for running a Team Fortress Classic
(TFC, 1999) dedicated server using BipOps. It is not Team Fortress 2, which is
[`../tf2`](../tf2).

Team Fortress Classic runs on the Half-Life Dedicated Server (HLDS, GoldSrc engine): a
native **32-bit** Linux server that SteamCMD downloads anonymously as Steam app 90 with
`+app_set_config 90 mod tfc` (about 1 GB). It runs headless and needs no Wine. The default
branch installs the 2023+ engine (build 10211, protocol 48), which matches the current
Steam client (app 20).

The install and launch logic is shared with the other HLDS games in
[`../_hlds`](../_hlds): `hlds-install.sh tfc` and `hlds-start.sh tfc ...`
(see [`../cs16`](../cs16) and [`../halflife`](../halflife)).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=tfc \
  -e TFC_HOSTNAME="BipOps Team Fortress Classic Server" \
  -e TFC_RCON_PASSWORD=youradminpassword \
  -e TFC_MAP=2fort \
  -p 27015:27015/udp \
  -v tfc-game:/game \
  -v tfc-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                               |
| ----- | -------- | --------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON)   |

The port is set by `TFC_PORT` (default 27015). Map the same number on the host: the
server advertises it to the Steam master server. GoldSrc RCON is UDP on the game port.

## Environment Variables

| Variable                | Default                              | Description                                                         |
| ----------------------- | ------------------------------------ | ------------------------------------------------------------------- |
| TFC_HOSTNAME            | "BipOps Team Fortress Classic Server" | Server name shown in the browser                                   |
| TFC_PASSWORD            | ""                                   | Password required to join. Blank = public server                    |
| TFC_RCON_PASSWORD       | ""                                   | Remote console password. Blank disables remote console              |
| TFC_PORT                | 27015                                | UDP game/query/RCON port (`-port`)                                  |
| TFC_MAP                 | 2fort                                | Map to load on startup. An unknown map falls back to the first map in the rotation |
| TFC_MAXPLAYERS          | 32                                   | Player slots (`-maxplayers`, engine limit 32)                       |
| TFC_MAPCYCLE            | 2fort,well,dustbowl,...              | Comma-separated map rotation (`bipops_mapcycle.txt`)                |
| TFC_TIMELIMIT           | 30                                   | Minutes before the map changes (`mp_timelimit`, 0 = no limit)       |
| TFC_FRAGLIMIT           | 0                                    | Frags that end the map (`mp_fraglimit`, 0 = no limit)               |
| TFC_FRIENDLYFIRE        | armor                                | Team damage: `off`, `armor` (armor only, the game's default), `half` or `full` (sets `mp_teamplay`) |
| TFC_AUTOTEAM            | 0                                    | Put joining players on a team automatically (`tfc_autoteam`)        |
| TFC_BALANCE_TEAMS       | 1                                    | Refuse joins to a team with more players (`tfc_balance_teams`)      |
| TFC_BALANCE_SCORES      | 1                                    | Refuse joins to the winning team (`tfc_balance_scores`)             |
| TFC_RESPAWNDELAY        | 0                                    | Seconds a killed player waits to respawn (`tfc_respawndelay`)       |
| TFC_PREMATCH            | 0                                    | Minutes of prematch, no scoring (`tfc_prematch`)                    |
| TFC_CLANBATTLE          | 0                                    | Clan battle mode (`tfc_clanbattle`)                                 |
| TFC_CLANBATTLE_PREMATCH | 0                                    | Minutes of prematch in clan battle mode (`tfc_clanbattle_prematch`) |
| TFC_CLANBATTLE_LOCKED   | 0                                    | Lock teams in clan battle mode (`tfc_clanbattle_locked`)            |
| TFC_LIMIT_<CLASS>       | 0                                    | Most players per team in a class, 0 = no limit (`cr_<class>`). Classes: SCOUT, SNIPER, SOLDIER, DEMOMAN, MEDIC, HWGUY, PYRO, SPY, ENGINEER |
| TFC_ALLTALK             | 0                                    | Both teams hear each other on voice (`sv_alltalk`)                  |
| TFC_FLASHLIGHT          | 1                                    | Allow the flashlight (`mp_flashlight`)                              |
| TFC_LAN                 | 0                                    | 1 = LAN only, 0 = internet-reachable                                |
| TFC_REGION              | 255                                  | Server browser region hint (255 = world)                            |
| TFC_DOWNLOADURL         | ""                                   | `sv_downloadurl` base URL for fast custom-content downloads         |
| HLDS_INSTALL_ATTEMPTS   | 3                                    | Install attempts before the server refuses to start                 |
| HLDS_BETA               | ""                                   | Steam beta branch of app 90                                          |

Switches accept `true`/`false` or `1`/`0`. Every cvar above is registered by the game
library `tfc/dlls/tfc.so` (checked with `cvarlist` on build 10211).

Friendly fire in TFC is the `mp_teamplay` bit field (1 = team play, always set):
`off` = 1301 (no health or armor damage), `armor` = 21 (no health damage, armor is
damaged), `half` = 651 (half health and armor damage), `full` = 1.

Stock maps (15): 2fort, avanti, badlands, casbah, crossover2, cz2, dustbowl, epicenter,
flagrun, hunted, push, ravelin, rock2, warpath, well. The default rotation is the shipped
`tfc/mapcycle.txt` (all but push).

No game server login token exists for GoldSrc. TFC ships no bots.

## Map Configs

On every map start the game runs `bipops.cfg` (`servercfgfile`), so the settings hold on
every map (tested: all settings above read back the same on the second map of the
rotation). The engine also runs `maps/<map>_load.cfg` if present (none ship), and the
shipped per-map files (`2fort.cfg`, `well.cfg`, ...) only print a line. A map's own
`info_tfdetect` entity can still set map-specific rules, as the map author intended.

## Custom Content And Backups

`/game/tfc_downloads` holds everything that is yours, and it is the backup folder:

- `bipops.cfg` and `bipops_mapcycle.txt`: rendered from the `TFC_*` variables on every
  start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after `bipops.cfg`. Kept across restarts.
- `maps/`, `sound/`, `models/`, ...: custom maps and content (searched after `tfc`).

There is no world: a restart ends the current match. With no players connected, the end of
a map waits up to 120 seconds in intermission before the next map loads.

## Notes

- The first map change of an HLDS server always loads the first map of the rotation file,
  so the shared launcher rewrites `bipops_mapcycle.txt` to begin after the starting map
  (the starting map is not played twice).
- `hlds_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `hlds_linux` runs directly with `-strictportbind`.
- Passwords are only in `bipops.cfg`. `hlds-start.sh` masks them in remote console lines,
  in cvar replies and in the server cvar list logged at each map start.
- `tfc_adminpwd` (TFC's in-game `admin` login) is always set blank and is not offered. Use
  the remote console instead.
- Player count: A2S on the game port (GameID 20, folder `tfc`). Ready:
  `Connection to Steam servers successful`.
- ReHLDS, Metamod and AMX Mod X are not included.
