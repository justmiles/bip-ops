# Day of Defeat Server

This directory contains the configuration and scripts for running a Day of Defeat (DoD 1.3,
2003, GoldSrc) dedicated server using BipOps. It is not Day of Defeat: Source, which is
[`../dods`](../dods).

Day of Defeat runs on the Half-Life Dedicated Server (HLDS, GoldSrc engine): a native
**32-bit** Linux server that SteamCMD downloads anonymously as Steam app 90 with
`+app_set_config 90 mod dod` (about 1.3 GB). It runs headless and needs no Wine. The default
branch installs the 2023+ engine (build 10211, protocol 48), which matches the current
Steam client (app 30).

The install and launch logic is shared with the other HLDS games in
[`../_hlds`](../_hlds): `hlds-install.sh dod` and `hlds-start.sh dod ...`
(see [`../cs16`](../cs16), [`../halflife`](../halflife) and [`../tfc`](../tfc)).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=dod \
  -e DOD_HOSTNAME="BipOps Day of Defeat Server" \
  -e DOD_RCON_PASSWORD=youradminpassword \
  -e DOD_MAP=dod_anzio \
  -p 27015:27015/udp \
  -v dod-game:/game \
  -v dod-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                               |
| ----- | -------- | --------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON)   |

The port is set by `DOD_PORT` (default 27015). Map the same number on the host: the
server advertises it to the Steam master server. GoldSrc RCON is UDP on the game port.

## Environment Variables

| Variable              | Default                        | Description                                                         |
| --------------------- | ------------------------------ | ------------------------------------------------------------------- |
| DOD_HOSTNAME          | "BipOps Day of Defeat Server"  | Server name shown in the browser                                    |
| DOD_PASSWORD          | ""                             | Password required to join. Blank = public server                    |
| DOD_RCON_PASSWORD     | ""                             | Remote console password. Blank disables remote console              |
| DOD_PORT              | 27015                          | UDP game/query/RCON port (`-port`)                                  |
| DOD_MAP               | dod_anzio                      | Map to load on startup. An unknown map falls back to the first map in the rotation |
| DOD_MAXPLAYERS        | 32                             | Player slots (`-maxplayers`, engine limit 32)                       |
| DOD_MAPCYCLE          | dod_anzio,dod_avalanche,...    | Comma-separated map rotation (`bipops_mapcycle.txt`)                |
| DOD_TIMELIMIT         | 30                             | Minutes before the map changes (`mp_timelimit`, 0 = no limit)       |
| DOD_FRIENDLYFIRE      | 0                              | Bullets and grenades hurt teammates (`mp_friendlyfire`)             |
| DOD_TKPENALTY         | 6                              | Team kills before a player is kicked (`mp_tkpenalty`)               |
| DOD_TEAMLIMIT         | 2                              | Team balance: refuse a join that would put a team this many players ahead, 0 = off (`mp_teamlimit`) |
| DOD_CLAN_MATCH        | 0                              | Clan match mode (`mp_clan_match`)                                   |
| DOD_CLAN_RESPAWNTIME  | 0                              | In a clan match, the shortest time in seconds between reinforcement waves (`mp_clan_respawntime`) |
| DOD_LIMIT_SNIPER      | -1                             | Players per sniper class, -1 = no limit, 0 = class off (`mp_limitalliesspring`, `mp_limitaxisscopedkar`, `mp_limitaxisfg42s`, `mp_limitbritsniper`) |
| DOD_LIMIT_MG          | -1                             | Players per machine gun class (`mp_limitallies30cal`, `mp_limitaxismg34`, `mp_limitaxismg42`, `mp_limitbritmg`) |
| DOD_LIMIT_ROCKET      | -1                             | Players per rocket class (`mp_limitalliesbazooka`, `mp_limitaxispschreck`, `mp_limitbritpiat`) |
| DOD_ALLTALK           | 0                              | Both teams hear each other on voice (`sv_alltalk`)                  |
| DOD_LAN               | 0                              | 1 = LAN only, 0 = internet-reachable                                |
| DOD_DOWNLOADURL       | ""                             | `sv_downloadurl` base URL for fast custom-content downloads         |
| HLDS_INSTALL_ATTEMPTS | 3                              | Install attempts before the server refuses to start                 |
| HLDS_BETA             | ""                             | Steam beta branch of app 90                                          |

Switches accept `true`/`false` or `1`/`0`. Every `mp_` cvar above is registered by the game
library `dod/dlls/dod.so` (read back over the remote console and A2S_RULES on build 10211).
Defaults are the library's own (`mp_tkpenalty 6`, `mp_teamlimit 2`, every class limit -1),
except the time limit (30, as the shipped `server.cfg`).

What the rules do, read from `dod.so`:

- `mp_teamlimit N` (N > 0): a player cannot join a team that already has N or more players
  than the other ("Uneven teams. Please join the team with fewer players.").
- Class limits count players in that class across the server; -1 is no limit, 0 closes the
  class, N caps it. The limit applies to each class separately (MG34 and MG42 are two
  classes; `mp_combinemglimits` stays 0).
- Reinforcement waves are set by each map (`dod_detect` entity). The only server cvar is
  `mp_clan_respawntime`, which applies in clan matches only and is a lower bound.
- Clan match: warmup until a team admin starts it over the remote console
  (`mp_clan_restartround 1`, or `mp_clan_readyrestart 1` to wait for both teams to say
  `ready`). Teams are fixed while a match runs.

Stock maps (22): dod_anzio, dod_avalanche, dod_caen, dod_charlie, dod_chemille,
dod_donner, dod_escape, dod_falaise, dod_flash, dod_flugplatz, dod_forest, dod_glider,
dod_jagd, dod_kalt, dod_kraftstoff, dod_merderet, dod_northbound, dod_saints, dod_sturm,
dod_switch, dod_vicenza, dod_zalec. The default rotation is the shipped `dod/mapcycle.txt`.

No game server login token exists for GoldSrc. Day of Defeat ships no bots.

## Map Configs

On every map start the game runs `bipops.cfg` (`servercfgfile`), so the settings hold on
every map. Each stock map also has its own `dod/<map>.cfg`, which the game runs too: it sets
only which classes exist on that map (`mp_alliesclasses`, `mp_axisclasses`) and whether
bazookas spawn (`mp_spawnbazookas`). BipOps leaves those to the map. Tested: on dod_charlie
then dod_flash, every BipOps setting read back unchanged while the class masks followed
each map's file.

## Custom Content And Backups

`/game/dod_downloads` holds everything that is yours, and it is the backup folder:

- `bipops.cfg` and `bipops_mapcycle.txt`: rendered from the `DOD_*` variables on every
  start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after `bipops.cfg`. Kept across restarts.
- `maps/`, `sound/`, `models/`, ...: custom maps and content (searched after `dod`).

There is no world: a restart ends the current match.

## Notes

- The first map change of an HLDS server always loads the first map of the rotation file,
  so the shared launcher rewrites `bipops_mapcycle.txt` to begin after the starting map
  (the starting map is not played twice).
- `hlds_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `hlds_linux` runs directly with `-strictportbind`.
- Passwords are only in `bipops.cfg`. `hlds-start.sh` masks them in remote console lines,
  in cvar replies and in the server cvar list logged at each map start. DoD has no password
  cvar of its own (checked in `dod.so`).
- `sv_region` is not in this engine build (no reply over the remote console), so it is
  not set.
- Player count: A2S on the game port (GameID 30, folder `dod`). Ready:
  `Connection to Steam servers successful`.
- ReHLDS, Metamod and AMX Mod X are not included.
