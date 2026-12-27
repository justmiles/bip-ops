# Sven Co-op Server

This directory contains the configuration and scripts for running a Sven Co-op
dedicated server using BipOps. Sven Co-op is a free co-operative game on a changed
GoldSrc (Half-Life) engine: players team up against monsters through single maps and
map campaigns, including a remake of the Half-Life campaign.

The server is its own Steam app, **276060** (not HLDS app 90), downloaded anonymously
by SteamCMD (about 2.7 GB). It is a native **32-bit** Linux server (`svends_i686`,
engine 5.0.1.8, build 10269, protocol 48) and needs no Wine. Players join with the free
Sven Co-op game, app 225840.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=svencoop \
  -e SVENCOOP_HOSTNAME="BipOps Sven Co-op Server" \
  -e SVENCOOP_RCON_PASSWORD=youradminpassword \
  -e SVENCOOP_MAP=svencoop1 \
  -p 27015:27015/udp \
  -v svencoop-game:/game \
  -v svencoop-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                             |
| ----- | -------- | ------------------------------------------------------- |
| 27015 | UDP      | Game traffic, Steam A2S query and remote console (RCON) |

The port is set by `SVENCOOP_PORT` (default 27015). Map the same number on the host:
the server advertises it to the Steam master server. The remote console is UDP on the
game port.

## Environment Variables

| Variable                     | Default                         | Description |
| ---------------------------- | ------------------------------- | ----------- |
| SVENCOOP_HOSTNAME            | "BipOps Sven Co-op Server"      | Server name shown in the browser |
| SVENCOOP_PASSWORD            | ""                              | Password required to join. Blank = public server |
| SVENCOOP_RCON_PASSWORD       | ""                              | Remote console password. Blank disables the remote console |
| SVENCOOP_PORT                | 27015                           | UDP game/query/RCON port (`-port`) |
| SVENCOOP_MAP                 | svencoop1                       | Map to load on startup. An unknown map falls back to the first map of the rotation |
| SVENCOOP_MAXPLAYERS          | 16                              | Player slots (`+maxplayers`; the engine caps it at 32) |
| SVENCOOP_MAPCYCLE            | the shipped `mapcycle.txt` list | Comma-separated map rotation (`bipops_mapcycle.txt`) |
| SVENCOOP_TIMELIMIT           | 0                               | Minutes before the map changes (`mp_timelimit`). 0 keeps each map's own limit (most set 60 to 120) |
| SVENCOOP_EMPTY_TIMELIMIT     | 10                              | Minutes an empty server stays on a map before it moves on (`mp_timelimit_empty`) |
| SVENCOOP_SURVIVAL            | 1                               | Survival mode (no respawning once it starts) on maps that support it (`mp_survival_starton`) |
| SVENCOOP_SURVIVAL_STARTDELAY | 30                              | Seconds after map start before survival mode begins (`mp_survival_startdelay`) |
| SVENCOOP_RESPAWNDELAY        | -1                              | Seconds before a dead player respawns (`mp_respawndelay`). -1 keeps each map's own |
| SVENCOOP_VOTEALLOW           | 1                               | Player votes for kick, ban, map change and survival mode (`mp_voteallow`) |
| SVENCOOP_ADMINS              | ""                              | Comma-separated Steam IDs of server admins (`STEAM_0:1:12345`); a leading `*` marks an owner |
| SVENCOOP_CONTACT             | ""                              | Admin contact shown to players (`sv_contact`) |
| SVENCOOP_DOWNLOADURL         | ""                              | `sv_downloadurl` base URL for fast custom-content downloads |

Switches (`SVENCOOP_SURVIVAL`, `SVENCOOP_VOTEALLOW`) accept `true`/`false` or `1`/`0`.

Every map in `svencoop/maps` ships with the server (107 maps plus the internal
`_server_start`), the Half-Life campaign remake (`hl_c00` to `hl_c18`, `hl_t00`) and the
They Hunger episodes (`th_ep1_00` ...) included: no files from the paid Half-Life are
needed. The Opposing Force and Blue Shift support scripts in `svencoop/` need the
owned games and are not used.

There is no difficulty setting: Sven Co-op 5 has one value per monster in `skill.cfg`
(no skill levels), and maps set `skill` themselves.

## Map Settings And Campaigns

Every map start runs `bipops.cfg` (through `+servercfgfile`), then the game's
`default_map_settings.cfg` and the map's own `maps/<map>.cfg`, which set the time
limit, respawn delay and more. So the managed rules hold on every map:

- `start.sh` feeds the server console from a FIFO, and its log filter runs
  `bipops_rules.cfg` again after every `Started map` line (time limit, empty-server time
  limit, survival start delay, respawn delay, votes).
- Survival mode is read only at map init. `start.sh` writes a copy of
  `default_map_settings.cfg` into `svencoop_addon` (searched before `svencoop`) with
  `mp_survival_starton` set, plus a copy of each shipped map cfg that sets it itself
  (snd, suspension, th_ep1_01 and five maps without survival). The copies start with a
  `// Generated by BipOps` line and are rebuilt at every start. A `default_map_settings.cfg`
  or map cfg of your own in `svencoop_addon` is left alone and wins.

Campaigns move on through their own level changes when players reach the end of a map.
When a map's time limit runs out, or an empty server reaches `SVENCOOP_EMPTY_TIMELIMIT`,
the server loads the next map of the rotation (also in the middle of a campaign): list
only the first map of each campaign in the rotation, and keep `SVENCOOP_TIMELIMIT` at 0
so campaign maps keep their own long limits.

## Admins

`svencoop_addon/admins.txt` is the admin list (`adminsfile`). `SVENCOOP_ADMINS` is written
into a block of that file marked `BipOps managed`, replaced at every start. Every other
line, such as entries you add by hand, is kept. Admins can use the shipped
PlayerManagement plugin commands (kick, ban, slay, ...) in game.

## Custom Content And Backups

`/game/svencoop_addon` is the game's own custom-content folder, searched before
`svencoop`. It holds everything that is yours, and it is the backup folder:

- `bipops.cfg`, `bipops_rules.cfg` and `bipops_mapcycle.txt`: rendered from the
  `SVENCOOP_*` variables on every start (edit the variables, not the files).
- `custom.cfg`: your own server commands, run after the BipOps settings at every map start.
- `admins.txt`: see Admins.
- `maps/`, `models/`, `sound/`, ...: custom maps and content.

The server keeps no player data between runs (scores, survival state and campaign
progress live only in memory; it writes only map node graphs and sound caches, which it
rebuilds). A restart ends the current match.

## Notes

- `svends_run` is not used: it relaunches the server after a crash, and the platform must
  see the exit. `svends_i686` runs directly with `-strictportbind`.
- 32-bit libraries: everything the engine and `server.so` need is in the image. Only the
  optional MySQL client libraries in `svencoop/dlls` miss `libssl.so.1.0.0`; nothing
  loads them.
- Passwords are only in `bipops.cfg`. The log filter masks them in remote console lines,
  cvar replies and the cvar list printed at every map change
  (`gameservers/_hlds/mask-passwords.sed`). `mp_logfile 0` keeps game logs out of
  `svencoop/logs`, where they would hold the remote console password in clear text.
- The admin list file is opened relative to `svencoop`, without the search path:
  `adminsfile "../svencoop_addon/admins.txt"` works, `admins.txt` in the addon folder or
  an absolute path is "not found".
- Player count: A2S on the game port (GameID 225840, folder `svencoop`); Sven Co-op ships
  no bots, and monsters are not players. Ready: `Connection to Steam servers successful`.
- Metamod, AMX Mod X and AngelScript plugins beyond the shipped PlayerManagement are not
  included.
