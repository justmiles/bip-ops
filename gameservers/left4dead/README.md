# Left 4 Dead Server

This directory contains the configuration and scripts for running a Left 4 Dead dedicated
server (SRCDS) using BipOps.

Left 4 Dead ships a native **32-bit** Linux dedicated server that SteamCMD downloads
anonymously (Steam app 222840, about 8.5 GB on disk), runs fully headless and needs no Wine.
The game folder is `left4dead`; The Sacrifice campaign ships in `left4dead_dlc3`.

## Install

`.bip-ops.yaml` has `steamid: 0`, so `update-game` runs `install.sh`, which uses the shared
Source installer `gameservers/_srcds/srcds-install.sh`:

- A plain anonymous Linux install is tried twice (`SRCDS_INSTALL_ATTEMPTS`, default 2).
- If the install is still incomplete, it runs the "Invalid platform" workaround reported
  for Left 4 Dead 2: in one anonymous session, install with the platform forced to
  windows, then force linux and install again with validate.
- Every attempt is checked: `srcds_run`, a Linux ELF `srcds_linux`, the engine and game
  libraries, the base content, each campaign's first map, the mission files, and an app
  manifest marked fully installed (`l4d-required.sh`).
- `start.sh` repeats the check and refuses to start a half install (update-game ignores
  the install script's exit status).

Tested 2026-12-26: plain installs of 222840 from an empty volume worked every time (build
26742533). Left 4 Dead 2 (222860, `srcds-install.sh 222860 left4dead2 ...`) also installed
with a plain Linux install, and with the workaround forced (`SRCDS_INSTALL_ATTEMPTS=0`)
(build 26770943). Neither showed "Invalid platform" that day.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=left4dead \
  -e L4D_HOSTNAME="BipOps Left 4 Dead Server" \
  -e L4D_GAMEMODE=coop \
  -e L4D_CAMPAIGN=hospital \
  -p 27015:27015/udp \
  -p 27015:27015/tcp \
  -v /path/to/gameservers/left4dead/game:/game \
  -v /path/to/gameservers/left4dead/backups:/backups \
  justmiles/bipops
```

## Required Ports

| Port  | Protocol | Description                                                    |
| ----- | -------- | -------------------------------------------------------------- |
| 27015 | UDP      | Game traffic and Steam A2S query (same port)                   |
| 27015 | TCP      | Remote console (only when `L4D_RCON_PASSWORD` is set)          |

The port is set by `L4D_PORT` (default 27015). Map the same number outside: the server
advertises it, and `-strictportbind` makes it fail instead of picking another port.

## Volume Mounts

| Host Path                                | Container Path | Description            |
| ---------------------------------------- | -------------- | ---------------------- |
| /path/to/gameservers/left4dead/game      | /game          | Game files directory   |
| /path/to/gameservers/left4dead/backups   | /backups       | Backup files directory |

## Environment Variables

| Variable          | Default                       | Description                                                                 |
| ----------------- | ----------------------------- | --------------------------------------------------------------------------- |
| L4D_HOSTNAME      | "BipOps Left 4 Dead Server"   | Server name (`hostname`)                                                    |
| L4D_PASSWORD      | ""                            | Password to join (`sv_password`). Blank = anyone with the address           |
| L4D_RCON_PASSWORD | ""                            | Remote console password. Blank turns the remote console off                 |
| L4D_GAMEMODE      | coop                          | `coop`, `versus` or `survival` (`mp_gamemode`, set before the map loads)    |
| L4D_DIFFICULTY    | Normal                        | `Easy`, `Normal`, `Hard` or `Impossible` (Expert). Versus is always Normal  |
| L4D_CAMPAIGN      | hospital                      | Starting campaign, see below                                                |
| L4D_ALLTALK       | false                         | `true`/`1` lets both teams hear each other (`sv_alltalk`)                   |
| L4D_PORT          | 27015                         | UDP game/query port, TCP remote console port                               |

Campaigns (`L4D_CAMPAIGN`): `hospital` (No Mercy), `garage` (Crash Course), `smalltown`
(Death Toll), `airport` (Dead Air), `farm` (Blood Harvest), `river` (The Sacrifice) and
`lighthouse` (The Last Stand, survival only). `start.sh` reads the campaign's mission file
and starts on its first map for the chosen mode (versus uses the `l4d_vs_` maps, survival
the first survival map). A campaign without that mode falls back to No Mercy.

There is no Steam game server token setting: Left 4 Dead predates them and has no
`sv_setsteamaccount`. SourceMod, Metamod and more than 8 players are not supported.

## Joining

The stock server only accepts players sent by the matchmaking lobby
(`sv_allow_lobby_connect_only 1`). BipOps sets it to 0, so players join by address:

1. Enable the developer console (Options > Keyboard/Mouse > Allow Developer Console).
2. Open it with `~` and run `connect <ip>:<port>` (add `password <pw>` first if set).
3. Friends join the same way, or through Steam: right-click a friend in the game > Join Game.

Co-op and survival hold 4 survivors; versus holds 8 (4 survivors, 4 infected).

To change mode or campaign, change the settings and restart the server, or from the
remote console: `mp_gamemode versus; changelevel l4d_vs_hospital01_apartment`.

## Backups

There is no world to save: **a restart ends the campaign in progress**. The backup folder
`/game/left4dead_bipops` holds `server.cfg` (rendered from the settings on every start),
`custom.cfg` (your own commands, run last) and `addons/` (custom campaign `.vpk` files).
A `.vpk` without the VPK file signature makes the server exit silently right after
"Console initialized.", so `start.sh` moves such files to `addons-rejected/` with a warning.
`start.sh` links them into `left4dead/cfg` and `left4dead/addons`.

## Metrics

`strategy: a2s` on the game port. The query answers with the live player count, including
while the empty server hibernates (`Server is hibernating`), so readiness and player count
keep working. The server prints no stable ready line. The server ignores A2S queries sent from
127.0.0.1, so the metrics block sets `host: container` (svc-metrics queries the container's own IPv4).
