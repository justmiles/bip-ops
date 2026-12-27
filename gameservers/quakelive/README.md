# Quake Live Server

This directory contains the configuration and scripts for running a Quake Live dedicated
server using BipOps.

The Quake Live Dedicated Server is Steam app 349090: a native Linux server that SteamCMD
downloads anonymously (about 1.1 GB). BipOps runs the 64-bit binary `qzeroded.x64` with
`LD_LIBRARY_PATH=/game/linux64` (what `run_server_x64.sh` does). Players join with the Quake
Live game (Steam app 282440).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=quakelive \
  -e QUAKELIVE_HOSTNAME="BipOps Quake Live Server" \
  -e QUAKELIVE_GAMETYPE=ca \
  -e QUAKELIVE_ADMINS=76561198000000000 \
  -p 27960:27960/udp \
  -v quakelive-game:/game \
  -v quakelive-backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                              |
| ----- | -------- | ---------------------------------------- |
| 27960 | UDP      | Game traffic and Steam (A2S) server query |

The port is set by `QUAKELIVE_PORT` (default 27960, `net_port`). Map the same number on the
host: the server advertises it to Steam. The ZeroMQ remote console and match statistics
sockets (TCP) are not enabled: both need a special client program.

## Environment Variables

| Variable               | Default                    | Description |
| ---------------------- | -------------------------- | ----------- |
| QUAKELIVE_HOSTNAME     | "BipOps Quake Live Server" | Server name in the browser (`sv_hostname`) |
| QUAKELIVE_PASSWORD     | ""                         | Password to join (`g_password`). Blank = public |
| QUAKELIVE_PORT         | 27960                      | UDP game and query port (`net_port`) |
| QUAKELIVE_MAXPLAYERS   | 16                         | Player slots (`sv_maxClients`, 2 to 32) |
| QUAKELIVE_GAMETYPE     | ffa                        | Game mode (factory): `ffa`, `duel`, `tdm`, `ca` (Clan Arena), `ctf`, `ft` (Freeze Tag), `dom` (Domination), `race`, `iffa`, `ictf`, `ift` (Instagib FFA, CTF, Freeze Tag) |
| QUAKELIVE_MAP          | ""                         | Starting map. Blank or not installed = a random map from the pool |
| QUAKELIVE_MAPPOOL      | ""                         | Comma-separated maps for the end-of-match vote, all played in `QUAKELIVE_GAMETYPE`. Blank = the stock pool for the mode |
| QUAKELIVE_ADMINS       | ""                         | Comma-separated SteamID64s added to `access.txt` as admins |
| QUAKELIVE_TAGS         | bipops                     | Browser tags (`sv_tags`, comma-separated) |
| QUAKELIVE_ALLOWVOTE    | true                       | Players can call votes (`g_allowVote`) |
| QUAKELIVE_LOCKGAMETYPE | false                      | Votes cannot change the game mode (adds 8 to `g_voteFlags`) |
| QUAKELIVE_INACTIVITY   | 0                          | Kick players inactive for this many seconds (`g_inactivity`, 0 = off) |
| QUAKELIVE_BOTS         | 0                          | Bots fill the server up to this many players and leave as people join (`bot_minplayers`) |
| QUAKELIVE_BOTSKILL     | 2                          | Bot skill 1 to 5 (`g_spSkill`) |
| QUAKELIVE_WORKSHOP     | ""                         | Comma-separated Steam Workshop item ids, downloaded at start (`workshop.txt`) |

Switches accept `true`/`false` or `1`/`0`. Every setting was checked on the running server
with a console query, again after a map and mode change.

Game rules such as time, frag, capture and round limits belong to the game mode's factory and
override `server.cfg`; players can change them with a vote. For other rules, put a custom
factory in `/game/quakelive/baseq3/scripts/<name>.factories` (see `server_readme.txt` in the
install) and use its id as `QUAKELIVE_GAMETYPE`.

Stock pools come from the files that ship with the server: `mappool_<mode>.txt` for ffa,
duel, tdm, ca, ctf and race, and the `|ft` and `|dom` lines of `mappool.txt`. The instagib
modes use the pool of their base mode. Pool maps that are not installed are left out, except
when Workshop items are set (their maps exist only once the server has downloaded them).

## Admins

`access.txt` holds admins, moderators and bans (`SteamID64|admin`, `|mod`, `|ban`). The game
rewrites it before every map load and at exit, so bans and moderators made in the game with
`/ban`, `/mod` and `/admin` stay. On each start BipOps adds the `QUAKELIVE_ADMINS` entries
and removes only admins it added earlier that are no longer in the list
(`baseq3/.bipops-admins`).

## Bots

`QUAKELIVE_BOTS` uses `bot_minplayers`: bots join until the server holds that many players and
stay across map and mode changes. They are not counted as players for the idle shutdown (the
Steam reply counts them as bots, and the metrics block sets `a2s.exclude_bots`).

## Custom Content And Backups

`/game/quakelive` is the server's `fs_homepath` and the backup folder. Game updates never
touch it:

- `baseq3/server.cfg`, `baseq3/workshop.txt` and `baseq3/bipops_mappool.txt`: rendered from
  the `QUAKELIVE_*` variables on every start (edit the variables, not the files).
- `baseq3/autoexec.cfg`: your own server commands, run after `server.cfg`.
- `baseq3/access.txt`: the access list.
- `baseq3/scripts/*.factories` and extra `.pk3` files: custom game modes and content.

Workshop items download to `/game/steamapps/workshop` at start (no login needed) and are not
backed up. There is no world: a restart ends the current match.

## Notes

- The server reads console commands on stdin. `start.sh` feeds it from a private FIFO
  (`~/.quakelive-console`) and sends `quit` on stop, so the access list is written before
  the exit. The game process ignores TERM.
- The console output is block-buffered on a pipe; `stdbuf -oL` makes it line-buffered.
- Passwords are only in `server.cfg`. Console replies for password cvars are masked in the log.
- `SteamAPI_Init() failed` at boot is normal: the server then initializes the Steam game
  server API ("Steam Gameserver initialized").
- Player count: A2S on the game port (GameID 282440), minus bots. Ready:
  `zmq stats and rcon passwords updated` (printed once, when the first map has loaded).
- minqlx and other plugins are not included.
