# CryoFall

This directory contains the configuration and scripts for running a CryoFall dedicated server using BipOps.

The server is the "CryoFall Dedicated Server" Steam tool (app 1061710, anonymous SteamCMD). It is a
.NET 6 application that runs natively on Linux: no Wine and no X server. `start.sh` installs the
.NET 6 runtime (6.0.36, checksum verified) into `/game/.dotnet` on first start, so the shared image
does not carry it for every other game.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=cryofall \
  -e CRYOFALL_SERVER_NAME="My CryoFall Server" \
  -e S6_KILL_GRACETIME=15000 \
  -p 6000:6000/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Stop it with `docker stop -t 30` so the world save can finish (see Saving below).

Players join from the game's main menu: **Servers** -> **Custom** -> add `<host>:6000`, then connect.

## Required Ports

| Port | Protocol | Description     |
| ---- | -------- | --------------- |
| 6000 | UDP      | Game connection |

The server also opens LAN discovery listeners (6100, 61000) and an outbound connection to the
AtomicTorch master server. Neither needs to be published.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

### Server settings (Data/SettingsServer.xml)

`SettingsServer.xml` holds server GUIDs the game generates and texts operators edit in game, so it
is never re-rendered. `start.sh` seeds it from `config/SettingsServer.default.xml` when it is missing
and then rewrites only these tags on every start. `&`, `<` and `>` are removed from values: the
server parses some of them as markup a second time and crashes on boot.

| Variable                   | Default                  | Description                                                                  |
| -------------------------- | ------------------------ | ---------------------------------------------------------------------------- |
| `CRYOFALL_SERVER_NAME`     | `BipOps CryoFall Server` | Server name (max 64 characters).                                             |
| `CRYOFALL_PORT`            | `6000`                   | UDP game port.                                                               |
| `CRYOFALL_MAX_PLAYERS`     | `50`                     | Max online players.                                                          |
| `CRYOFALL_PUBLIC`          | `0`                      | `1` lists the server in the in-game Community servers list.                  |
| `CRYOFALL_NO_CLIENT_MODS`  | `0`                      | `1` disables client-side mods (recommended for PvP).                         |
| `CRYOFALL_AUTOSAVE_MINUTES`| `15`                     | Autosave interval (game default is 60).                                      |
| `CRYOFALL_OPERATORS`       | _(unset)_                | Comma-separated operator (admin) names. Only written when set.               |
| `CRYOFALL_MODERATORS`      | _(unset)_                | Comma-separated moderator names. Only written when set.                      |
| `CRYOFALL_DESCRIPTION`     | _(unset)_                | Server description. Only written when set; otherwise edit it in game.        |
| `CRYOFALL_WELCOME_MESSAGE` | _(unset)_                | Welcome message. Only written when set; otherwise edit it in game.           |

### Server rates (Data/ServerRates.config)

The server writes the full, commented rates file on every start and keeps values that are set.
`start.sh` only touches the keys named here.

| Variable         | Default   | Description                                                                                       |
| ---------------- | --------- | ------------------------------------------------------------------------------------------------- |
| `CRYOFALL_PVP`   | _(unset)_ | `1` PvP, `0` PvE. Unset keeps the file's value (game default PvE).                                |
| `CRYOFALL_RATES` | _(unset)_ | Extra rates as `Key=value;Key=value`, e.g. `LearningPointsGainMultiplier=2;CraftingSpeedMultiplier=2`. Keys are the names in `ServerRates.config`. |

### Other

| Variable                      | Default | Description                                                     |
| ----------------------------- | ------- | --------------------------------------------------------------- |
| `CRYOFALL_LOG_RETENTION_DAYS` | `7`     | Server and chat log files in `Data/Logs`, `Data/ChatLogs` older than this are deleted at start. |
| `S6_KILL_GRACETIME`           | `3000`  | s6 grace (ms) before it kills processes on container stop. Set `15000` for CryoFall (see Saving). |

## Saving

The server loads `Data/Saves/Save0.save` (`loadOrNew` creates a new world when there is none).
On SIGTERM it logs `Received process exit call - trying to gracefully shutdown...`, saves, and
compresses the save in the background, about 5 seconds for a new world and longer as the world
grows. s6 sends KILL `S6_KILL_GRACETIME` ms after its shutdown TERM (default 3000), which cuts that
compression short and loses the stop save, so run CryoFall with `S6_KILL_GRACETIME=15000` and give
the container runtime a stop timeout above that. The save is written to a temp folder and moved
into place, so an interrupted stop keeps the previous save. The world also autosaves every
`CRYOFALL_AUTOSAVE_MINUTES`.

## Backups

`backupdir` is `/game/Data`: saves, settings, rates, mods config and the server icon. The .NET
runtime and the game files are not backed up.

## Metrics

CryoFall prints performance stats every 20 seconds, including `**players_online_count: <avg> (<highest>)`
for the window. svc-metrics uses `logregex` with `count_pattern` on the highest value, so a player
online at any point in the window counts. The ready signal is
`UDPServer: Socket-server listening on 0.0.0.0:6000 (UDP)`. Both lines come from a live v1.33.1.15
server.

## Notes

- Hardware guidance from the developer: about 1.5 GB RAM for 30 players, 2 GB for 100-200. The
  game simulation cannot use more than two CPU cores. A new world measured about 1.1 GB working
  set idle.
- Scripts are compiled on every start into `/tmp/AtomicTorchStudio` (a few seconds).
- To wipe the world, delete `/game/Data/Saves` while the server is stopped.
