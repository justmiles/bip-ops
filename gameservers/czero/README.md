# Counter-Strike: Condition Zero Server

This directory contains the configuration and scripts for running a Counter-Strike: Condition
Zero (2004, GoldSrc) dedicated server using BipOps. It is not Counter-Strike 1.6
([`../cs16`](../cs16)), Counter-Strike: Source ([`../css`](../css)) or Counter-Strike 2
([`../cs2`](../cs2)).

Condition Zero runs on the Half-Life Dedicated Server (HLDS, GoldSrc engine): a native
**32-bit** Linux server that SteamCMD downloads anonymously as Steam app 90 with
`+app_set_config 90 mod czero` (about 1.3 GB). The `czero` folder builds on `cstrike`
(`fallback_dir "cstrike"` in `czero/liblist.gam`), so the install holds both. It runs
headless and needs no Wine. The default branch installs the 2023+ engine (build 10211,
protocol 48), which matches the current Steam client (app 80).

The install and launch logic is shared with the other HLDS games in
[`../_hlds`](../_hlds): `hlds-install.sh czero` and `hlds-start.sh czero ...`. The settings
follow Counter-Strike 1.6; the difference is the official bots.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=czero \
  -e CZERO_HOSTNAME="BipOps Condition Zero Server" \
  -e CZERO_RCON_PASSWORD=youradminpassword \
  -e CZERO_MAP=de_dust2_cz \
  -e CZERO_BOT_QUOTA=10 \
  -p 27015:27015/udp \
  -v czero-game:/game \
  -v czero-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                               |
| ----- | -------- | --------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON)   |

The port is set by `CZERO_PORT` (default 27015). Map the same number on the host: the
server advertises it to the Steam master server. GoldSrc RCON is UDP on the game port.

## Environment Variables

| Variable                  | Default                          | Description                                                         |
| ------------------------- | -------------------------------- | ------------------------------------------------------------------- |
| CZERO_HOSTNAME            | "BipOps Condition Zero Server"   | Server name shown in the browser                                    |
| CZERO_PASSWORD            | ""                               | Password required to join. Blank = public server                    |
| CZERO_RCON_PASSWORD       | ""                               | Remote console password. Blank disables remote console              |
| CZERO_PORT                | 27015                            | UDP game/query/RCON port (`-port`)                                  |
| CZERO_MAP                 | de_dust2_cz                      | Map to load on startup. An unknown map falls back to the first map in the rotation |
| CZERO_MAXPLAYERS          | 16                               | Slots for players and bots together (`-maxplayers`, engine limit 32) |
| CZERO_MAPCYCLE            | de_dust2_cz,de_inferno_cz,...    | Comma-separated map rotation (`bipops_mapcycle.txt`)                |
| CZERO_BOT_QUOTA           | 6                                | Number of bots (`bot_quota`, 0 = none). Capped at 21 on expert      |
| CZERO_BOT_DIFFICULTY      | normal                           | `easy`, `normal`, `hard` or `expert` (or 0-3, `bot_difficulty`)     |
| CZERO_BOT_AUTO_VACATE     | 1                                | A bot leaves whenever a player needs its slot (`bot_auto_vacate`)   |
| CZERO_BOT_WAIT_FOR_PLAYER | 1                                | Bots join only once a player is on the server (`bot_join_after_player`) |
| CZERO_TIMELIMIT           | 20                               | Minutes before the map changes (`mp_timelimit`, 0 = no limit)       |
| CZERO_MAXROUNDS           | 0                                | Rounds per map (`mp_maxrounds`, 0 = unlimited)                      |
| CZERO_WINLIMIT            | 0                                | Rounds a team must win to end the map (`mp_winlimit`, 0 = off)      |
| CZERO_ROUNDTIME           | 5                                | Round length in minutes (`mp_roundtime`)                            |
| CZERO_FREEZETIME          | 6                                | Freeze/buy time at round start (seconds)                            |
| CZERO_STARTMONEY          | 800                              | Starting money (`mp_startmoney`)                                    |
| CZERO_FRIENDLYFIRE        | 0                                | Enable friendly fire                                                |
| CZERO_ALLTALK             | 0                                | Let both teams hear each other on voice                             |
| CZERO_AUTOTEAMBALANCE     | 1                                | Auto-balance team sizes                                             |
| CZERO_LIMITTEAMS          | 2                                | Max team size difference before balancing                           |
| CZERO_LAN                 | 0                                | 1 = LAN only, 0 = internet-reachable                                |
| CZERO_DOWNLOADURL         | ""                               | `sv_downloadurl` base URL for fast custom-content downloads         |
| HLDS_INSTALL_ATTEMPTS     | 3                                | Install attempts before the server refuses to start                 |
| HLDS_BETA                 | ""                               | Steam beta branch of app 90                                          |

Switches (`CZERO_FRIENDLYFIRE`, `CZERO_ALLTALK`, `CZERO_AUTOTEAMBALANCE`, `CZERO_LAN`,
`CZERO_BOT_AUTO_VACATE`, `CZERO_BOT_WAIT_FOR_PLAYER`) accept `true`/`false` or `1`/`0`.

Condition Zero maps (`czero/maps`): cs_downed_cz, cs_havana_cz, cs_italy_cz, cs_militia_cz,
cs_office_cz, de_airstrip_cz, de_aztec_cz, de_cbble_cz, de_chateau_cz, de_corruption_cz,
de_dust2_cz, de_dust_cz, de_fastline_cz, de_inferno_cz, de_piranesi_cz, de_prodigy_cz,
de_sienna_cz, de_stadium_cz, de_tides_cz, de_torn_cz, de_truth_cz, de_vostok_cz. The
Counter-Strike 1.6 maps in `cstrike/maps` (de_dust2, de_nuke, ...) also load, through the
fallback folder. Their bot navigation files ship with Condition Zero, but the de_nuke one is
from an older version of the map ("The AI navigation data is from a different version of this
map."); bots still play there. The single-player Deleted Scenes missions are a separate app
and are not installed.

No game server login token exists for GoldSrc: the server lists itself on the Steam master
server without one.

## Bots

The official Condition Zero bots work on the dedicated server:

- `bot_quota` bots join, split between the teams. Bots and players share the slots.
- With `CZERO_BOT_AUTO_VACATE` on (default) the server keeps one slot free and a bot
  leaves whenever a player takes a slot, so at most `CZERO_MAXPLAYERS - 1` bots play.
- With `CZERO_BOT_WAIT_FOR_PLAYER` on (default) bots join only once a player is on the
  server, so an empty server idles with no bots.
- `BotProfile.db` has 21 expert profiles; on expert more bots would never join and the
  server would print "All bot profiles at this difficulty level are in use." every frame,
  so the template caps the quota at 21. Hard has 38 profiles.
- Bots need a navigation file per map. Every stock map ships one. On a custom map without
  one, the first bot builds it (`Connecting navigation areas...` in the log; de_dust2 took
  13 s and de_inferno about 1 minute at a full core; A2S does not answer meanwhile), saves
  `czero/maps/<map>.nav`, and the game library then quits the dedicated server (it
  segfaults in the Steam shutdown, exit 139). `start.sh` relaunches on that map, which now loads the new file.
- Bots do not count as players: the server list (A2S) reply counts them as players and
  reports them in its bots field. The `metrics` block sets `exclude_bots`, so a server with
  only bots reports 0 players and still stops when idle. Right after a map change one
  sample can count a few reconnecting bots as players; the next one is 0 again.

## Custom Content And Backups

`/game/czero_downloads` holds everything that is yours, and it is the backup folder:

- `bipops.cfg` and `bipops_mapcycle.txt`: rendered from the `CZERO_*` variables on every
  start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after `bipops.cfg`. Kept across restarts.
- `maps/`, `sound/`, `models/`, ...: custom maps and content. The engine searches this
  folder after `czero`, and clients download missing files from the server.

There is no world: a restart ends the current match.

## Install Checks

App 90 is known to download incompletely. `hlds-install.sh` checks for the engine, the
`valve` and `czero` folders, `czero/dlls/cs.so`, the maps, the `cstrike` folder named by
`fallback_dir` with its maps, and a manifest with `SharedDepots` and `mod czero`. It
retries with `validate` (3 attempts). `hlds-start.sh` runs the same check and exits with an
error instead of starting a half install.

## Notes

- The first map change of an HLDS server always loads the first map of the rotation file,
  so the shared launcher rewrites `bipops_mapcycle.txt` to begin after the starting map
  (the starting map is not played twice).
- `hlds_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `hlds_linux` runs directly with `-strictportbind`.
- Passwords are only in `bipops.cfg`. The engine logs remote console commands with the
  password, echoes a queried password cvar, and with `log on` lists `sv_password` at every
  map start; `hlds-start.sh` masks all three.
- Player count: A2S on the game port, bots excluded. Ready: `Connection to Steam servers successful`.
- ReHLDS, Metamod and AMX Mod X are not included.
