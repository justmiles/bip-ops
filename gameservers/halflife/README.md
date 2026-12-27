# Half-Life Server

This directory contains the configuration and scripts for running a Half-Life (1998)
multiplayer deathmatch dedicated server using BipOps. It is not Half-Life Deathmatch:
Source, which is [`../hldms`](../hldms).

Half-Life runs on the Half-Life Dedicated Server (HLDS, GoldSrc engine): a native
**32-bit** Linux server that SteamCMD downloads anonymously as Steam app 90 with
`+app_set_config 90 mod valve` (about 930 MB). It runs headless and needs no Wine. The
default branch installs the 2023+ engine (build 10211, protocol 48), which matches the
current Steam client (app 70). `valve` is the base game folder; the app manifest records
`mod valve` like any other mod, so the shared install check covers it unchanged.

The install and launch logic is shared with the other HLDS games in
[`../_hlds`](../_hlds): `hlds-install.sh valve` and `hlds-start.sh valve ...`
(see [`../cs16`](../cs16)).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=halflife \
  -e HALFLIFE_HOSTNAME="BipOps Half-Life Server" \
  -e HALFLIFE_RCON_PASSWORD=youradminpassword \
  -e HALFLIFE_MAP=crossfire \
  -p 27015:27015/udp \
  -v halflife-game:/game \
  -v halflife-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                               |
| ----- | -------- | --------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON)   |

The port is set by `HALFLIFE_PORT` (default 27015). Map the same number on the host: the
server advertises it to the Steam master server. GoldSrc RCON is UDP on the game port.

## Environment Variables

| Variable               | Default                              | Description                                                         |
| ---------------------- | ------------------------------------ | ------------------------------------------------------------------- |
| HALFLIFE_HOSTNAME      | "BipOps Half-Life Server"            | Server name shown in the browser                                    |
| HALFLIFE_PASSWORD      | ""                                   | Password required to join. Blank = public server                    |
| HALFLIFE_RCON_PASSWORD | ""                                   | Remote console password. Blank disables remote console              |
| HALFLIFE_PORT          | 27015                                | UDP game/query/RCON port (`-port`)                                  |
| HALFLIFE_MAP           | crossfire                            | Map to load on startup. An unknown map falls back to the first map in the rotation |
| HALFLIFE_MAXPLAYERS    | 16                                   | Player slots (`-maxplayers`, engine limit 32)                       |
| HALFLIFE_MAPCYCLE      | crossfire,stalkyard,bounce,...       | Comma-separated map rotation (`bipops_mapcycle.txt`)                |
| HALFLIFE_TIMELIMIT     | 15                                   | Minutes before the map changes (`mp_timelimit`, 0 = no limit)       |
| HALFLIFE_FRAGLIMIT     | 50                                   | Frags that end the map (`mp_fraglimit`, 0 = no limit)               |
| HALFLIFE_TEAMPLAY      | 0                                    | Team deathmatch (`mp_teamplay`); teams are player models            |
| HALFLIFE_TEAMLIST      | hgrunt;scientist                     | Team models in team play (`mp_teamlist`, `;`-separated)             |
| HALFLIFE_FRIENDLYFIRE  | 0                                    | Teammates can hurt each other (team play only)                      |
| HALFLIFE_WEAPONSTAY    | 0                                    | Weapons stay on the map after pickup (`mp_weaponstay`)              |
| HALFLIFE_FALLDAMAGE    | 0                                    | Realistic falling damage (`mp_falldamage`; off = fixed 10 damage)   |
| HALFLIFE_FLASHLIGHT    | 1                                    | Allow the flashlight (`mp_flashlight`)                              |
| HALFLIFE_ALLTALK       | 0                                    | Everyone hears everyone on voice (`sv_alltalk`, matters in team play) |
| HALFLIFE_LAN           | 0                                    | 1 = LAN only, 0 = internet-reachable                                |
| HALFLIFE_REGION        | 255                                  | Server browser region hint (255 = world)                            |
| HALFLIFE_DOWNLOADURL   | ""                                   | `sv_downloadurl` base URL for fast custom-content downloads         |
| HLDS_INSTALL_ATTEMPTS  | 3                                    | Install attempts before the server refuses to start                 |
| HLDS_BETA              | ""                                   | Steam beta branch of app 90 (e.g. `steam_legacy` for pre-2023 clients) |

Switches (`HALFLIFE_TEAMPLAY`, `_FRIENDLYFIRE`, `_WEAPONSTAY`, `_FALLDAMAGE`, `_FLASHLIGHT`,
`_ALLTALK`, `_LAN`) accept `true`/`false` or `1`/`0`. Every cvar above is read by the game
library `valve/dlls/hl.so` (checked on build 10211).

Multiplayer maps (the 19 stock maps with deathmatch spawns): boot_camp, bounce,
contamination, crossfire, datacore, disposal, doublecross, frenzy, gasworks, lambda_bunker,
pool_party, rapidcore, rocket_frenzy, rustmill, snark_pit, stalkyard, subtransit, undertow,
xen_dm. The other maps in `valve/maps` are the single-player campaign.

No game server login token exists for GoldSrc. Half-Life ships no bots.

## Custom Content And Backups

`/game/valve_downloads` holds everything that is yours, and it is the backup folder:

- `bipops.cfg` and `bipops_mapcycle.txt`: rendered from the `HALFLIFE_*` variables on every
  start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after `bipops.cfg`. Kept across restarts.
- `maps/`, `sound/`, `models/`, ...: custom maps and content. The engine searches this
  folder after `valve`, also when `valve` is the game being run (tested: the settings file,
  the map rotation and a custom map in `valve_downloads/maps` all load from there).

There is no world: a restart ends the current match. With no players connected, the end of
a map waits up to 120 seconds in intermission before the next map loads.

## Notes

- The first map change of an HLDS server always loads the first map of the rotation file,
  so the shared launcher rewrites `bipops_mapcycle.txt` to begin after the starting map
  (the starting map is not played twice).
- `hlds_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `hlds_linux` runs directly with `-strictportbind`.
- Passwords are only in `bipops.cfg`. `hlds-start.sh` masks them in remote console lines
  and in cvar replies (`"sv_password" is "***"`).
- Player count: A2S on the game port (GameID 70, folder `valve`). Ready:
  `Connection to Steam servers successful`.
- ReHLDS, Metamod and AMX Mod X are not included.
