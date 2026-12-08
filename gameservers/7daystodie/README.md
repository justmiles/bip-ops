# 7 Days to Die Server

This directory contains the configuration and scripts for running a 7 Days to Die dedicated
server using BipOps.

7 Days to Die ships a native 64-bit Linux Unity dedicated server that SteamCMD downloads
anonymously (Steam appid 294420) and runs fully headless (`-batchmode -nographics`) with no
Wine or X display. Settings are rendered into `serverconfig.xml` from environment variables.

The environment variable prefix is `SDTD_` (not `7DAYSTODIE_`) because shell identifiers
cannot start with a digit.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=7daystodie \
  -e SDTD_SERVER_NAME="BipOps 7 Days to Die Server" \
  -e SDTD_MAX_PLAYERS=8 \
  -p 26900:26900/udp \
  -v /path/to/gameservers/7daystodie/game:/game \
  -v /path/to/gameservers/7daystodie/backups:/backups \
  justmiles/bipops
```

First boot downloads the server via SteamCMD (about 12 GB) and, with `SDTD_GAME_WORLD=RWG`,
generates a random world, which can take several minutes. Connect from the in-game
**Join a Game** screen by IP and port.

## Required Ports

| Port  | Protocol | Description                         |
| ----- | -------- | ----------------------------------- |
| 26900 | UDP      | Game traffic (`SDTD_PORT`)          |

BipOps disables Steam Networking (`ServerDisabledNetworkProtocols=SteamNetworking`), so only
the game port is needed. Telnet (8081) listens inside the container but is not published, and
without `SDTD_TELNET_PASSWORD` it only accepts local connections. The web dashboard is off.

## Volume Mounts

| Host Path                                | Container Path | Description            |
| ---------------------------------------- | -------------- | ---------------------- |
| /path/to/gameservers/7daystodie/game     | /game          | Game files directory   |
| /path/to/gameservers/7daystodie/backups  | /backups       | Backup files directory |

Saves and generated worlds live under `/game/sdtd-data` (the `UserDataFolder`), which is what
BipOps backs up.

## Environment Variables

| Variable                    | Default                                    | Description                                                                  |
| --------------------------- | ------------------------------------------ | ---------------------------------------------------------------------------- |
| `SDTD_SERVER_NAME`          | `BipOps 7 Days to Die Server`              | Server name shown in the browser                                             |
| `SDTD_SERVER_DESCRIPTION`   | `A 7 Days to Die server hosted with BipOps` | Server description                                                           |
| `SDTD_PASSWORD`             | _(empty)_                                  | Password to join (empty = none)                                              |
| `SDTD_REGION`               | `NorthAmericaEast`                         | Server list region (`NorthAmericaEast`, `NorthAmericaWest`, `CentralAmerica`, `SouthAmerica`, `Europe`, `Russia`, `Asia`, `MiddleEast`, `Africa`, `Oceania`) |
| `SDTD_PORT`                 | `26900`                                    | UDP game port                                                                |
| `SDTD_VISIBILITY`           | `2`                                        | `2` = public, `1` = friends only, `0` = not listed                           |
| `SDTD_MAX_PLAYERS`          | `8`                                        | Maximum players                                                              |
| `SDTD_GAME_WORLD`           | `Navezgane`                                | `Navezgane` (fixed map) or `RWG` (random world generation)                   |
| `SDTD_WORLD_SEED`           | `bipops`                                   | Seed for `RWG` worlds                                                        |
| `SDTD_WORLD_SIZE`           | `6144`                                     | `RWG` world size in blocks (6144, 8192 or 10240)                |
| `SDTD_GAME_NAME`            | `BipOps`                                   | Save name; changing it starts a new save                                     |
| `SDTD_SANDBOX_CODE`        | `AAAJABJACJADJARFBNC`                      | Difficulty, loot, zombie, blood moon, XP and day-length rules as one code (default: Adventurer). See below |
| `SDTD_PVP_MODE`             | `3`                                        | `0` no killing, `1` kill allies only, `2` kill strangers only, `3` kill everyone |
| `SDTD_EAC_ENABLED`          | `true`                                     | Easy Anti-Cheat (clients with EAC off cannot join while `true`)              |
| `SDTD_TELNET_PASSWORD`      | _(empty)_                                  | Telnet password; empty restricts telnet to local connections                 |

## Gameplay Rules (Sandbox Code)

Since V 3.x the game no longer has separate settings for difficulty, loot abundance, zombie
speed, blood moon frequency, XP, day length or death penalty. They are all encoded in one
`SandboxCode`. To change them, open **New Game > Sandbox Options** in the game client,
adjust the rules, click **Copy Code**, and set `SDTD_SANDBOX_CODE` to the pasted value.

## Player Count

`svc-metrics` uses the `logregex` strategy: it counts `Player connected` and
`Player disconnected` lines in the server log (entity id based, no names or Steam IDs
are reported).
