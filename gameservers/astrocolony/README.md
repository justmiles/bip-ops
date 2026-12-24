# Astro Colony

This directory contains the configuration and scripts for running an Astro Colony dedicated server using BipOps.

The server is the Linux "Astro Colony Dedicated Server" Steam tool (app 2934900, anonymous
SteamCMD; app 2662210 is the Windows build). It is a native Linux Unreal Engine 4.27 binary
(`AstroColony/Binaries/Linux/AstroColonyServer`): no Wine and no X server. The install is about
340 MB.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=astrocolony \
  -e ASTROCOLONY_SERVER_NAME="My Astro Colony Server" \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players join from the in-game server browser (search for the server name).

## Required Ports

| Port  | Protocol | Variable                 | Description                                              |
| ----- | -------- | ------------------------ | -------------------------------------------------------- |
| 7777  | UDP      | `ASTROCOLONY_PORT`       | Game port. Advertised by A2S; see the note below.        |
| 27015 | UDP      | `ASTROCOLONY_QUERY_PORT` | Steam socket: A2S query and Steam P2P game traffic.      |

`-Port` works on the current build (tested 2026-12-24): any port number can be used, so several
servers can share a host. With Steam up the server uses the Steam net driver and binds a UDP
socket only on the query port; game traffic goes over Steam networking. A2S still advertises the
game port, so publish both ports with the same external and internal numbers.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

`config/ServerSettings.ini` is rendered to
`/game/AstroColony/Saved/Config/LinuxServer/ServerSettings.ini`
(section `[/Script/ACFeature.EHServerSubsystem]`) on every start.

| Variable                           | Default                      | Description                                                        |
| ---------------------------------- | ---------------------------- | ------------------------------------------------------------------ |
| `ASTROCOLONY_SERVER_NAME`          | `BipOps Astro Colony Server` | Name in the server browser (`-SteamServerName`).                   |
| `ASTROCOLONY_PASSWORD`             | _(empty)_                    | `ServerPassword`. Written only to the ini, never logged.           |
| `ASTROCOLONY_MAX_PLAYERS`          | `5`                          | `MaxPlayers`.                                                      |
| `ASTROCOLONY_ADMINS`               | _(empty)_                    | `AdminList`: comma-separated SteamID64s.                           |
| `ASTROCOLONY_SEED`                 | _(unset)_                    | `Seed` for a new world. Ignored once a save exists.                |
| `ASTROCOLONY_AUTOSAVE_MINUTES`     | `2`                          | `AutosaveInterval` in minutes. This is also the most progress a stop can lose. |
| `ASTROCOLONY_AUTOSAVES_COUNT`      | `5`                          | `AutosavesCount`: autosave files kept.                             |
| `ASTROCOLONY_SHARED_TECHNOLOGIES`  | `True`                       | `SharedTechnologies`: research is shared by all players.           |
| `ASTROCOLONY_OXYGEN_CONSUMPTION`   | `True`                       | `OxygenConsumption`.                                               |
| `ASTROCOLONY_FREE_CONSTRUCTION`    | `False`                      | `FreeConstruction`: build without resources.                       |
| `ASTROCOLONY_PORT`                 | `7777`                       | Game port (`-Port`).                                               |
| `ASTROCOLONY_QUERY_PORT`           | `27015`                      | Steam query port (`-QueryPort`).                                   |

`ShouldLoadLatestSavegame` is always `True`, so a restart loads the newest autosave instead of
starting a new world.

## Saves and Backups

- Saves: `/game/AstroColony/Saved/SaveGames/DedicatedServer/Autosave_<date>_<h>-<m>.sav`. The
  server autosaves every `ASTROCOLONY_AUTOSAVE_MINUTES`, also while it is empty and paused, and
  keeps the newest `ASTROCOLONY_AUTOSAVES_COUNT` files.
- **No save on stop.** The server exits at once on SIGTERM without saving and has no console or
  RCON to request a save, so up to one autosave interval of progress is lost when the server stops.
- Backups (`backupdir`) cover all of `/game/AstroColony/Saved`: saves plus the config files.

## Metrics

- Player count: Steam A2S on the query port (`strategy: a2s`).
- Ready: the log line `server create success`, printed about 2 seconds after launch.
