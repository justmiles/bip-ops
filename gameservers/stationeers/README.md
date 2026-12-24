# Stationeers Server

This directory contains the configuration and scripts for running a Stationeers
dedicated server using BipOps.

Stationeers ships a native 64-bit Linux dedicated server (Unity) that SteamCMD
downloads anonymously (server appid 600760). The binary is
`rocketstation_DedicatedServer.x86_64` and it runs headless with
`-batchmode -nographics`. No Wine and no X display are involved. It needs
glibc 2.34 or newer (the image has 2.39).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=stationeers \
  -e STATIONEERS_SERVER_NAME="BipOps Stationeers Server" \
  -e STATIONEERS_WORLD=Lunar \
  -p 27016:27016/udp \
  -v /path/to/gameservers/stationeers/game:/game \
  -v /path/to/gameservers/stationeers/backups:/backups \
  justmiles/bipops
```

Players join from **Join Game** in the main menu: pick the server from the list
(when `STATIONEERS_SERVER_VISIBLE=true`) or enter the host IP and port directly.

## Required Ports

| Port  | Protocol | Description                                       |
| ----- | -------- | ------------------------------------------------- |
| 27016 | UDP      | Game traffic (RakNet), set by `STATIONEERS_GAME_PORT` |

The server binds nothing else: the `UpdatePort` (Steam query) setting is not
opened by current builds. It lists itself on the RocketWerkz session list with
its public IP (looked up at boot) and `STATIONEERS_GAME_PORT`, so map the same
port number on the host as inside the container.

## Volume Mounts

| Host Path                                 | Container Path | Description            |
| ----------------------------------------- | -------------- | ---------------------- |
| /path/to/gameservers/stationeers/game     | /game          | Game files directory   |
| /path/to/gameservers/stationeers/backups  | /backups       | Backup files directory |

Saves live in `/game/saves/<save name>/` (the backup source). The server writes
its settings to `/game/setting.xml` on every start from the variables below.

## Environment Variables

| Variable                       | Default                     | Description |
| ------------------------------ | --------------------------- | ----------- |
| `STATIONEERS_SERVER_NAME`      | `BipOps Stationeers Server` | Name shown in the server list |
| `STATIONEERS_SAVE_NAME`        | `BipOps`                    | Save to load; a new world is created when none exists with this name |
| `STATIONEERS_WORLD`            | `Lunar`                     | World for a new save: `Lunar` (Moon), `Mars2`, `Europa`, `Mimas`, `Venus`, `Vulcan` |
| `STATIONEERS_DIFFICULTY`       | `Normal`                    | Difficulty for a new save: `Creative`, `Easy`, `Normal`, `Stationeer` |
| `STATIONEERS_MAX_PLAYERS`      | `8`                         | Maximum connected players |
| `STATIONEERS_PASSWORD`         | _(empty)_                   | Join password (empty = none) |
| `STATIONEERS_ADMIN_PASSWORD`   | _(empty)_                   | In-game admin password (empty = none) |
| `STATIONEERS_GAME_PORT`        | `27016`                     | UDP game port |
| `STATIONEERS_SERVER_VISIBLE`   | `true`                      | List the server in the in-game server browser |
| `STATIONEERS_SAVE_INTERVAL`    | `120`                       | Seconds between autosaves |
| `STATIONEERS_AUTO_PAUSE`       | `true`                      | Pause the world and autosave when the last player leaves |

`STATIONEERS_WORLD` and `STATIONEERS_DIFFICULTY` only apply when a new save is
created. Changing them later does not rebuild an existing world; pick a new
`STATIONEERS_SAVE_NAME` for a fresh world.

## Saving

The Linux server has no working console (its console setup calls a
Windows-only function and is skipped), no RCON, and it does not save when it
receives SIGTERM (checked 2026-12-24: `Shutting down...` and no save). The
only way to send it a `save` command is `serverrun` from a game client with a
matching `ServerAuthSecret`. Progress is kept by the server's own saves:

- an autosave every `STATIONEERS_SAVE_INTERVAL` seconds while players are
  connected, and
- with `STATIONEERS_AUTO_PAUSE=true`, an autosave as soon as the last player
  leaves, after which the world is paused.

Autosave is skipped while the world is paused. An empty server is paused (a
fresh boot with no players stays paused even with `STATIONEERS_AUTO_PAUSE=false`:
no autosave ran in 13 minutes at a 60 second interval), so nothing changes in
the world and there is nothing new to save. Stopping an empty server therefore
loses nothing, and the next start loads the same save
(`file: Loaded /game/saves/<save name>/<save name>.save`). Stopping it while
players are still connected loses at most one save interval, so ask players to
leave first.

## Notes

- Player count and ready signal: there is no RCON or Steam query, and the
  join/leave log lines have not been checked against a real client yet, so
  metrics are off (`strategy: none`). svc-metrics reports the server ready after
  its default delay with `server_ready: false`, so BipOps never idle-stops it.
  The log line `registered with session #<n>` marks the end of boot.
- Memory: an empty new Lunar world uses about 7 GB RSS on boot.
- The log is filtered of harmless GPU shader warnings, which a headless Unity
  server prints by the hundred.
