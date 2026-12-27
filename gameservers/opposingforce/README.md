# Half-Life: Opposing Force Server

This directory contains the configuration and scripts for running a Half-Life: Opposing
Force multiplayer dedicated server (deathmatch and Capture the Flag) using BipOps.

Opposing Force runs on the Half-Life Dedicated Server (HLDS, GoldSrc engine): a native
**32-bit** Linux server that SteamCMD downloads anonymously as Steam app 90 with
`+app_set_config 90 mod gearbox` (about 1.2 GB, build 10211, protocol 48). It runs
headless and needs no Wine. The mod folder is `gearbox`; it builds on the `valve` files,
and the shared install check covers both folders (engine, `valve/liblist.gam`,
`gearbox/liblist.gam`, `gearbox/dlls/opfor.so`, the maps and an app manifest for mod
`gearbox`). Players need Half-Life: Opposing Force (Steam app 50).

The install and launch logic is shared with the other HLDS games in
[`../_hlds`](../_hlds): `hlds-install.sh gearbox` and `hlds-start.sh gearbox ...`
(see [`../halflife`](../halflife)).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=opposingforce \
  -e OPFOR_HOSTNAME="BipOps Opposing Force Server" \
  -e OPFOR_RCON_PASSWORD=youradminpassword \
  -e OPFOR_MAP=op4_bootcamp \
  -p 27015:27015/udp \
  -v opfor-game:/game \
  -v opfor-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                             |
| ----- | -------- | ------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON) |

The port is set by `OPFOR_PORT` (default 27015). Map the same number on the host: the
server advertises it to the Steam master server. GoldSrc RCON is UDP on the game port.

## Environment Variables

| Variable               | Default                          | Description                                                          |
| ---------------------- | -------------------------------- | -------------------------------------------------------------------- |
| OPFOR_HOSTNAME         | "BipOps Opposing Force Server"   | Server name shown in the browser                                     |
| OPFOR_PASSWORD         | ""                               | Password required to join. Blank = public server                     |
| OPFOR_RCON_PASSWORD    | ""                               | Remote console password. Blank disables remote console               |
| OPFOR_PORT             | 27015                            | UDP game/query/RCON port (`-port`)                                   |
| OPFOR_MAP              | op4_bootcamp                     | Map to load on startup. An unknown map falls back to the first map in the rotation |
| OPFOR_MAXPLAYERS       | 16                               | Player slots (`-maxplayers`, engine limit 32)                        |
| OPFOR_MAPCYCLE         | op4_bootcamp,op4_datacore,...    | Comma-separated map rotation (`bipops_mapcycle.txt`); may mix modes  |
| OPFOR_TIMELIMIT        | 15                               | Minutes before the map changes (`mp_timelimit`, 0 = no limit)        |
| OPFOR_FRAGLIMIT        | 50                               | Frags that end a deathmatch map (`mp_fraglimit`, 0 = no limit)       |
| OPFOR_TEAMPLAY         | 0                                | Team deathmatch on deathmatch maps (`mp_teamplay`); teams are player models |
| OPFOR_TEAMLIST         | otis;massn                       | Team models in team play (`mp_teamlist`, `;`-separated)              |
| OPFOR_FRIENDLYFIRE     | 0                                | Teammates can hurt each other (team play and CTF)                    |
| OPFOR_WEAPONSTAY       | 0                                | Weapons stay on the map after pickup (`mp_weaponstay`)               |
| OPFOR_FALLDAMAGE       | 0                                | Realistic falling damage (`mp_falldamage`; off = fixed 10 damage)    |
| OPFOR_FLASHLIGHT       | 1                                | Allow the flashlight (`mp_flashlight`)                               |
| OPFOR_CTF_CAPTURELIMIT | 5                                | Flag captures that end a CTF map (`mp_ctf_capture`, 0 = no limit)    |
| OPFOR_CTF_AUTOTEAM     | 0                                | Force joining players onto the smaller CTF team (`mp_ctf_autoteam`)  |
| OPFOR_LAN              | 0                                | 1 = LAN only, 0 = internet-reachable                                 |
| OPFOR_DOWNLOADURL      | ""                               | `sv_downloadurl` base URL for fast custom-content downloads          |
| HLDS_INSTALL_ATTEMPTS  | 3                                | Install attempts before the server refuses to start                  |
| HLDS_BETA              | ""                               | Steam beta branch of app 90                                          |

Switches accept `true`/`false` or `1`/`0`. Every cvar above was read back from the
running server over the remote console (build 10211), also after a map change.
`sv_alltalk` is not offered: the Opposing Force game library does not register it.

## Game Modes And Maps

The mode follows the map, not a setting. Maps whose world sets `defaultctf 1` (they also
carry an `info_ctfdetect` entity) run Capture the Flag; all others run deathmatch (team
deathmatch with `OPFOR_TEAMPLAY`). `mp_ctfplay` stays 0 and does nothing. A rotation can
mix both: tested `op4_bootcamp -> op4ctf_crash -> op4_datacore` and
`op4ctf_chasm -> op4_bootcamp -> op4ctf_crash`; each map ran its own rules (a CTF map ends
with team and flag statistics, a deathmatch map does not).

- Deathmatch (13): op4_bootcamp, op4_datacore, op4_demise, op4_disposal, op4_gasworks,
  op4_kbase, op4_kndyone, op4_meanie, op4_outpost, op4_park, op4_repent, op4_rubble,
  op4_xendance.
- Capture the Flag (11): op4ctf_biodomes, op4ctf_chasm, op4ctf_crash, op4ctf_dam,
  op4ctf_gunyard, op4ctf_hairball, op4ctf_mortar, op4ctf_power, op4ctf_repent,
  op4ctf_wonderland, op4ctf_xendance.
- Command points (1): op4cp_park, a CTF-rules map where teams hold four command points
  that score every 30 seconds.

The `of*` maps in `gearbox/maps` are the single-player campaign and are not offered.

The game's first map change always loads the first map of the rotation file. The shared
launcher (`../_hlds/hlds-start.sh`, all HLDS games) therefore rewrites `bipops_mapcycle.txt` to begin after the starting map, so the starting
map is not played twice. The Steam server browser shows the game type of the map the
server started on ("Opposing Force" or "OpFor CTF") until the next restart; the rules
themselves change with every map.

No game server login token exists for GoldSrc. Opposing Force ships no bots.

## Custom Content And Backups

`/game/gearbox_downloads` holds everything that is yours, and it is the backup folder:

- `bipops.cfg` and `bipops_mapcycle.txt`: rendered from the `OPFOR_*` variables on every
  start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after `bipops.cfg`. Kept across restarts.
- `maps/`, `sound/`, `models/`, ...: custom maps and content. The engine searches this
  folder after `gearbox`.

There is no world: a restart ends the current match. With no players connected, the end of
a map waits 120 seconds in intermission before the next map loads.

## Notes

- `hlds_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `hlds_linux` runs directly with `-strictportbind`.
- Passwords are only in `bipops.cfg`. `hlds-start.sh` masks them in remote console lines,
  in cvar replies and in the `Server cvar` lines logged at every map start. Opposing Force
  has no password cvar of its own.
- Player count: A2S on the game port (GameID 50, folder `gearbox`). Ready:
  `Connection to Steam servers successful`.
- ReHLDS, Metamod and AMX Mod X are not included.
