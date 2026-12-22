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
  -p 26900:26900/udp -p 26901:26901/udp -p 26902:26902/udp -p 26903:26903/udp \
  -v /path/to/gameservers/7daystodie/game:/game \
  -v /path/to/gameservers/7daystodie/backups:/backups \
  justmiles/bipops
```

First boot downloads the server via SteamCMD (about 12 GB) and, with `SDTD_GAME_WORLD=RWG`,
generates a random world, which can take several minutes. Connect from the in-game
**Join a Game** screen by IP and port.

## Required Ports

| Port  | Protocol | Description                                                          |
| ----- | -------- | -------------------------------------------------------------------- |
| 26900 | UDP      | Game port (`SDTD_PORT`), used for the server list                    |
| 26901 | UDP      | `SDTD_PORT` + 1 (Steam)                                              |
| 26902 | UDP      | `SDTD_PORT` + 2 (LiteNetLib game networking, what clients join on)   |
| 26903 | UDP      | `SDTD_PORT` + 3 (reserved)                                           |

Clients compute the extra ports from the game port themselves, so all four must be reachable
at exactly `SDTD_PORT` + 0..3 (a contiguous block). Steam Networking is disabled
(`ServerDisabledNetworkProtocols=SteamNetworking`). Telnet (8081) listens inside the container but is not published, and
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
| `SDTD_CROSSPLATFORM`        | `EOS`                                      | `None` runs Steam-only (no EOS/crossplay); EOS outage workaround, pair with EAC off |
| `SDTD_TELNET_PASSWORD`      | _(empty)_                                  | Telnet password; empty restricts telnet to local connections                 |
| `SDTD_WEBSITE_URL`          | _(empty)_                                  | Website shown as a clickable link in the server browser                       |
| `SDTD_LANGUAGE`             | `English`                                  | Primary server language, in English (e.g. `German`)                           |
| `SDTD_LOGIN_CONFIRMATION_TEXT` | _(empty)_                               | If set, players must confirm this message before joining                      |
| `SDTD_RESERVED_SLOTS`       | `0`                                        | Slots only usable by players with the required permission level               |
| `SDTD_ADMIN_SLOTS`          | `0`                                        | Extra slots admins can use when the server is full                            |
| `SDTD_VIEW_DISTANCE`        | `12`                                       | Max view distance a client may request (6 to 12); high values cost RAM/CPU    |
| `SDTD_MAX_ZOMBIES`          | `64`                                       | World-wide zombie cap; heavy CPU impact                                       |
| `SDTD_MAX_ANIMALS`          | `50`                                       | World-wide animal cap                                                         |
| `SDTD_BUILD_CREATE`         | `false`                                    | Creative/cheat mode                                                           |
| `SDTD_SAFE_ZONE_LEVEL`      | `5`                                        | Players at or below this level get a spawn safe zone                          |
| `SDTD_SAFE_ZONE_HOURS`      | `5`                                        | In-game hours the spawn safe zone lasts                                       |
| `SDTD_SPAWN_NEAR_FRIEND`    | `2`                                        | `0` disabled, `1` always, `2` forest biome only                               |
| `SDTD_CAMERA_RESTRICTION`   | `0`                                        | `0` free, `1` first person only, `2` third person only                        |
| `SDTD_BEDROLL_DEAD_ZONE`    | `15`                                       | Zombie-free box radius around a bedroll (blocks)                              |
| `SDTD_BEDROLL_EXPIRY_DAYS`  | `45`                                       | Real days a bedroll stays active after its owner was last online              |
| `SDTD_LANDCLAIM_COUNT`      | `5`                                        | Maximum land claims per player                                                |
| `SDTD_LANDCLAIM_SIZE`       | `41`                                       | Blocks protected by a keystone                                                |
| `SDTD_LANDCLAIM_DEAD_ZONE`  | `30`                                       | Minimum blocks between keystones                                              |
| `SDTD_LANDCLAIM_EXPIRY_DAYS` | `7`                                       | Real days offline before claims expire                                        |
| `SDTD_LANDCLAIM_DECAY_MODE` | `0`                                        | Offline decay: `0` slow, `1` fast, `2` none until expiry                      |
| `SDTD_LANDCLAIM_ONLINE_DURABILITY` | `4`                                 | Block hardness multiplier in a claim, owner online (`0` = indestructible)     |
| `SDTD_LANDCLAIM_OFFLINE_DURABILITY` | `4`                                | Block hardness multiplier in a claim, owner offline (`0` = indestructible)    |
| `SDTD_LANDCLAIM_OFFLINE_DELAY` | `0`                                     | Minutes after logout before a claim switches to offline durability            |

## Gameplay Rules (Sandbox Code)

Since V 3.x the game no longer has separate settings for difficulty, loot abundance, zombie
speed, blood moon frequency, XP, day length or death penalty. They are all encoded in one
`SandboxCode`. To change them, open **New Game > Sandbox Options** in the game client,
adjust the rules, click **Copy Code**, and set `SDTD_SANDBOX_CODE` to the pasted value.

## Player Count

`svc-metrics` uses the `logregex` strategy: it tracks `GMSG: Player '<name>' joined the game`
and `GMSG: Player '<name>' left the game` lines in the server log. The name keeps the join/leave set
balanced and is shown in the BipOps player list (`report_names: true`).

## Known Log Noise

Every boot logs about 100 lines like
`ERROR: Shader Game Particles/shader_gas_lit shader is not supported on this GPU (none of subshaders/fallbacks are suitable)`,
and a few more as assets stream in. They are harmless. The server runs with `-batchmode -nographics`
(the same flags as the shipped `startserver.sh`), so Unity has a null graphics device and cannot compile
any client shader. The server never renders, so nothing is lost. Do not drop `-nographics` to silence
them: that would need a real or virtual display for no gain.
