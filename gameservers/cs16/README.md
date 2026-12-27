# Counter-Strike 1.6 Server

This directory contains the configuration and scripts for running a Counter-Strike 1.6
dedicated server using BipOps.

Counter-Strike 1.6 runs on the Half-Life Dedicated Server (HLDS, GoldSrc engine): a native
**32-bit** Linux server that SteamCMD downloads anonymously as Steam app 90 with
`+app_set_config 90 mod cstrike` (about 1 GB). It runs headless and needs no Wine. The
default branch installs the 2023+ engine (build 10211, protocol 48), which matches the
current Steam client (app 10).

The install and launch logic is shared with the other HLDS games in
[`../_hlds`](../_hlds): `hlds-install.sh <mod>` and `hlds-start.sh <mod> ...`.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=cs16 \
  -e CS16_HOSTNAME="BipOps Counter-Strike 1.6 Server" \
  -e CS16_RCON_PASSWORD=youradminpassword \
  -e CS16_MAP=de_dust2 \
  -p 27015:27015/udp \
  -v cs16-game:/game \
  -v cs16-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                               |
| ----- | -------- | --------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON)   |

The port is set by `CS16_PORT` (default 27015). Map the same number on the host: the
server advertises it to the Steam master server. GoldSrc RCON is UDP on the game port.

## Environment Variables

| Variable             | Default                              | Description                                                         |
| -------------------- | ------------------------------------ | ------------------------------------------------------------------- |
| CS16_HOSTNAME        | "BipOps Counter-Strike 1.6 Server"   | Server name shown in the browser                                    |
| CS16_PASSWORD        | ""                                   | Password required to join. Blank = public server                    |
| CS16_RCON_PASSWORD   | ""                                   | Remote console password. Blank disables remote console              |
| CS16_PORT            | 27015                                | UDP game/query/RCON port (`-port`)                                  |
| CS16_MAP             | de_dust2                             | Map to load on startup. An unknown map falls back to the first map in the rotation |
| CS16_MAXPLAYERS      | 16                                   | Player slots (`-maxplayers`, engine limit 32)                       |
| CS16_MAPCYCLE        | de_dust2,de_inferno,de_nuke,...      | Comma-separated map rotation (`bipops_mapcycle.txt`)                |
| CS16_TIMELIMIT       | 20                                   | Minutes before the map changes (`mp_timelimit`, 0 = no limit)       |
| CS16_MAXROUNDS       | 0                                    | Rounds per map (`mp_maxrounds`, 0 = unlimited)                      |
| CS16_WINLIMIT        | 0                                    | Rounds a team must win to end the map (`mp_winlimit`, 0 = off)      |
| CS16_ROUNDTIME       | 5                                    | Round length in minutes (`mp_roundtime`)                            |
| CS16_FREEZETIME      | 6                                    | Freeze/buy time at round start (seconds)                            |
| CS16_STARTMONEY      | 800                                  | Starting money (`mp_startmoney`)                                    |
| CS16_FRIENDLYFIRE    | 0                                    | Enable friendly fire                                                |
| CS16_ALLTALK         | 0                                    | Let both teams hear each other on voice                             |
| CS16_AUTOTEAMBALANCE | 1                                    | Auto-balance team sizes                                             |
| CS16_LIMITTEAMS      | 2                                    | Max team size difference before balancing                           |
| CS16_LAN             | 0                                    | 1 = LAN only, 0 = internet-reachable                                |
| CS16_REGION          | 255                                  | Server browser region hint (255 = world)                            |
| CS16_DOWNLOADURL     | ""                                   | `sv_downloadurl` base URL for fast custom-content downloads         |
| HLDS_INSTALL_ATTEMPTS| 3                                    | Install attempts before the server refuses to start                      |
| HLDS_BETA            | ""                                   | Steam beta branch of app 90 (e.g. `steam_legacy` for pre-2023 clients) |

Switches (`CS16_FRIENDLYFIRE`, `CS16_ALLTALK`, `CS16_AUTOTEAMBALANCE`, `CS16_LAN`) accept `true`/`false` or `1`/`0`.

Stock maps: as_oilrig, cs_747, cs_assault, cs_backalley, cs_estate, cs_havana, cs_italy,
cs_militia, cs_office, cs_siege, de_airstrip, de_aztec, de_cbble, de_chateau, de_dust,
de_dust2, de_inferno, de_nuke, de_piranesi, de_prodigy, de_storm, de_survivor, de_torn,
de_train, de_vertigo.

No game server login token exists for GoldSrc: the server lists itself on the Steam master
server without one. Counter-Strike 1.6 ships no bots.

## Custom Content And Backups

`/game/cstrike_downloads` holds everything that is yours, and it is the backup folder:

- `bipops.cfg` and `bipops_mapcycle.txt`: rendered from the `CS16_*` variables on every
  start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after `bipops.cfg`. Kept across restarts.
- `maps/`, `sound/`, `models/`, ...: custom maps and content. The engine searches this
  folder after `cstrike`, and clients download missing files from the server.

There is no world: a restart ends the current match.

## Install Checks

App 90 is known to download incompletely. `hlds-install.sh` checks for the engine, the
`valve` and `cstrike` folders, `cstrike/dlls/cs.so`, the maps, and a manifest with
`SharedDepots` and `mod cstrike`. It retries with `validate` (3 attempts). `hlds-start.sh` runs the same check and exits
with an error instead of starting a half install.

## Notes

- The first map change of an HLDS server always loads the first map of the rotation file,
  so the shared launcher rewrites `bipops_mapcycle.txt` to begin after the starting map
  (the starting map is not played twice).
- `hlds_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `hlds_linux` runs directly with `-strictportbind`.
- Passwords are only in `bipops.cfg`. The engine logs remote console commands with the
  password (`Rcon: "rcon <challenge> <password> ..."`) and echoes a queried password cvar
  (`"sv_password" is "..."`); `hlds-start.sh` masks both.
- The 32-bit engine loads Steamworks from `~/.steam/sdk32/steamclient.so`; the copy in
  `/game` fails with "Unable to initialize Steam", so the script links SteamCMD's.
- Player count: A2S on the game port. Ready: `Connection to Steam servers successful`.
- ReHLDS, Metamod and AMX Mod X are not included.
