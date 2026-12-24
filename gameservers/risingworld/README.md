# Rising World Server

This directory contains the configuration and scripts for running a Rising World
(the Unity version) dedicated server using BipOps.

Rising World ships a native 64-bit Linux dedicated server that SteamCMD
downloads anonymously (server appid 339010, public branch). The binary is
`RisingWorldServer.x64` and it runs headless with `-batchmode -nographics`. No
Wine and no X display are involved. The legacy Java game is the `java` beta
branch and is not supported here.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=risingworld \
  -e RISINGWORLD_SERVER_NAME="BipOps Rising World Server" \
  -e RISINGWORLD_QUERY_PORT=4254 \
  -p 4255:4255/udp \
  -p 4254:4254/tcp -p 4254:4254/udp \
  -v /path/to/gameservers/risingworld/game:/game \
  -v /path/to/gameservers/risingworld/backups:/backups \
  justmiles/bipops
```

Players join from **Multiplayer**: pick the server from the list (when
`RISINGWORLD_SERVER_VISIBLE=True`) or use direct connect with the host IP and
the game port.

## Required Ports

| Port | Protocol | Description |
| ---- | -------- | ----------- |
| 4255 | UDP      | Game traffic (ENet), set by `RISINGWORLD_GAME_PORT` |
| 4254 | TCP      | Query webserver (JSON over HTTP), used by the server list. Always the game port minus 1 |
| 4254 | UDP      | Steam game server port. Always the game port minus 1 |

The query port cannot be configured on its own: it is always
`RISINGWORLD_GAME_PORT - 1`. Map both ports to the same numbers on the host.
`RISINGWORLD_QUERY_PORT` only tells svc-metrics where to poll; keep it equal to
the game port minus 1.

## Volume Mounts

| Host Path                                 | Container Path | Description            |
| ----------------------------------------- | -------------- | ---------------------- |
| /path/to/gameservers/risingworld/game     | /game          | Game files directory   |
| /path/to/gameservers/risingworld/backups  | /backups       | Backup files directory |

Worlds live in `/game/Worlds/<world name>/` as SQLite databases (the backup
source). Server logs are also written to `/game/Logs/`.

## Environment Variables

| Variable                       | Default                      | Description |
| ------------------------------ | ---------------------------- | ----------- |
| `RISINGWORLD_SERVER_NAME`      | `BipOps Rising World Server` | Name shown in the server list |
| `RISINGWORLD_PASSWORD`         | _(empty)_                    | Join password (empty = none) |
| `RISINGWORLD_MAX_PLAYERS`      | `16`                         | Maximum online players |
| `RISINGWORLD_GAME_PORT`        | `4255`                       | UDP game port; the query port is this minus 1 |
| `RISINGWORLD_QUERY_PORT`       | `4254`                       | Port svc-metrics polls for the player count (game port minus 1) |
| `RISINGWORLD_SERVER_VISIBLE`   | `True`                       | `True` lists the server in the in-game server list |
| `RISINGWORLD_ADMINS`           | _(empty)_                    | Admin Steam IDs (UIDs), separated by semicolons |
| `RISINGWORLD_WORLD_NAME`       | `BipOps`                     | World to load; a new world is created when none exists with this name |
| `RISINGWORLD_GAME_MODE`        | `Survival`                   | `Survival` or `Creative`, for a new world |
| `RISINGWORLD_WORLD_TYPE`       | `Default`                    | `Default`, `Superflat` or `FlatIslands`, for a new world |
| `RISINGWORLD_SEED`             | _(empty)_                    | World seed for a new world (empty = random) |
| `RISINGWORLD_PVP`              | `False`                      | `True` advertises the server as PvP |
| `RISINGWORLD_PAUSE_WHEN_EMPTY` | `True`                       | Pause time, growth and NPCs while nobody is online |
| `RISINGWORLD_PLUGINS_ENABLED`  | `False`                      | Load Java plugins from `/game/Plugins` (starts a JVM with a 1 GB heap) |

These are passed to the server as `+Key=value` launch overrides on every start.
Every other setting lives in `/game/server.properties`, which the server creates
from `server.example.properties` on first start; edits there are kept.

## Saving and Stopping

The world is stored in SQLite (WAL mode) and changes are written as they happen.
On SIGTERM (container stop, BipOps stop) the server shuts down cleanly and
closes its databases, so nothing is lost on a normal stop. Verified 2026-12-24:
`Meta.db` is rewritten at stop and the same world loads on the next start
(`Load world 'BipOps'`, no new sector generated).

## Metrics

svc-metrics uses the `http` strategy: `GET /` on the query port returns JSON
with a `playercount` field. The first answer also marks the server ready (the
webserver starts just before `Dedicated server is ready!`). The Steam query
port does not answer A2S.

## Notes

- First boot of a new world takes about 45 seconds; later boots about 5 seconds.
- Idle memory is about 0.8 GB with plugins off.
- The query webserver binds without `SO_REUSEADDR`. `start.sh` waits for old
  connections on the query port to leave TIME_WAIT before a restart inside the
  same container, or the server exits with `Address already in use`.
