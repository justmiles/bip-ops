# Everlast: Undying Tale

This directory contains the configuration and scripts for running an Everlast: Undying Tale
dedicated server using BipOps.

The server is the native Linux build (.NET native AOT, `Raptor.Game`, headless, no X display)
from the anonymous SteamCMD app 4268160, about 1.2 GB. The game itself is app 3818450. Upstream
docs: https://github.com/In-Spades/everlast-dedicated-server (the developer's own installers and
settings reference).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=everlast \
  -e EVERLAST_SERVER_NAME="My Everlast Server" \
  -e EVERLAST_DIFFICULTY=Psychic \
  -p 9003:9003/udp \
  -p 27019:27019/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players find the server in the in-game server browser by name, or add it by address.

## Required Ports

| Port  | Protocol | Description                                                   |
| ----- | -------- | ------------------------------------------------------------- |
| 9003  | UDP      | Game connection (`EVERLAST_PORT`)                             |
| 27019 | UDP      | Steam query / server browser, answers A2S (`EVERLAST_QUERY_PORT`) |

Publish both with the same number outside as inside: the server advertises them to Steam. The
query port is always set explicitly, because the game's fallback (27016 + game port % 5) clashes
with other servers on the same host.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

| Variable                 | Default                  | Description |
| ------------------------ | ------------------------ | ----------- |
| `EVERLAST_SERVER_NAME`   | `BipOps Everlast Server` | Name in the server browser. |
| `EVERLAST_WORLD_NAME`    | the server name          | World name players see. |
| `EVERLAST_DESCRIPTION`   | _(empty)_                | Short description for the server browser. |
| `EVERLAST_PASSWORD`      | _(empty)_                | Join password. Empty means anyone can join. Never logged. |
| `EVERLAST_MAX_PLAYERS`   | `100`                    | Players online at once, 1 to 1000. |
| `EVERLAST_DIFFICULTY`    | `Psychic`                | `Hylic`, `Psychic`, `Pneumonic`, `Pyrrhic`, `Sufferer` or `OneShot`. **Only used when the world is created**; changing it later does nothing. |
| `EVERLAST_PVP`           | `true`                   | Player versus player. |
| `EVERLAST_DEATH_PENALTY` | `DeathContainer`         | `DeathContainer` (items go to Death's shop) or `KeepInventory`. |
| `EVERLAST_XP_RATE`       | `1`                      | XP multiplier, 0.1 to 10. |
| `EVERLAST_GATHER_RATE`   | `1`                      | Gathering multiplier, 0.1 to 10. |
| `EVERLAST_LOOT_RATE`     | `1`                      | Loot multiplier, 0.1 to 10. |
| `EVERLAST_ADMINS`        | _(empty)_                | Comma-separated SteamID64s. The released server grants admins nothing yet. |
| `EVERLAST_REGION`        | `Usa`                    | Region in the server browser: `Usa`, `Eu` or `Oce`. |
| `EVERLAST_PUBLIC`        | `true`                   | List the server in the Steam server browser (`AdvertiseServer`). |
| `EVERLAST_PORT`          | `9003`                   | Game port. |
| `EVERLAST_QUERY_PORT`    | `27019`                  | Query port. |
| `EVERLAST_WORLD`         | `World`                  | World folder name. A new name starts a new world. |

## Files

Everything lives in `/game/everlast-data` (the backup directory):

- `appsettings.json`: server settings. `start.sh` sets the managed network keys, turns off the
  game's crash reporting to its developer (Sentry) and keeps the log level at Information. Other
  keys (respawn scaling, AFK) are kept, so they can be edited by hand.
- `Worlds/<world>/worldsettings.json`: world settings. The managed keys above are set on each
  start; everything else is kept.
- `Worlds/<world>/save/` and `save.json`: the world (SQLite).

The logs (`Worlds/<world>/server.log`, `server_bootstrap.log`) are symlinks into
`/game/everlast-logs`, so backups skip them. The previous run's log is kept as
`<world>.previous.log`.

## Notes

- **Saving on stop.** The server saves on SIGTERM. With nobody online it saves and exits in about
  1.5 seconds. With players online it would first run a 2 minute warning countdown, longer than
  any container stop grace, so `start.sh` sends a second SIGTERM, which cancels the countdown
  ("Shutdown countdown cancelled - proceeding with immediate shutdown"). The populated path has
  not been measured with real players.
- **inotify.** The server's config loader watches its JSON files. Every process of one uid on the
  host shares the inotify instance limit (often 128), and the server dies at boot when it is used
  up. `start.sh` sets `DOTNET_USE_POLLING_FILE_WATCHER=1`.
- **Players and readiness.** The query port only answers A2S while the server is listed, so
  `start.sh` asks the server's control socket (`Raptor.Game --admin status`) every 30 seconds and
  logs `[BipOps] Players online N/max` when the count changes. Ready is the game's
  `[SERVER_READY]` line.
- **Admin commands.** `Raptor.Game --admin status|say <text>|kick <uid>|maxplayers <n>|stop` with
  `--LaunchConfig:DataRoot=/game/everlast-data --LaunchConfig:WorldName=World`, run in `/game`.
- **Resources** (build 0.13044.0, empty world): about 2 GB RSS and 0.5 to 0.6 of a core.
