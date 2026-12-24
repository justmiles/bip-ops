# Beasts of Bermuda

This directory contains the configuration and scripts for running a Beasts of Bermuda dedicated
server using BipOps.

The server is the "Beasts of Bermuda Dedicated Server" Steam tool (app 882430, anonymous
SteamCMD). The depot ships a Windows build (`WindowsServer/`) and a native Linux Unreal Engine 4
build (`LinuxServer/BeastsOfBermuda/Binaries/Linux/BeastsOfBermudaServer`) of the same Steam
build; BipOps runs the Linux one, with no Wine and no X server. The install is about 7.3 GB (both
builds are always downloaded). Tested on Steam build 27636487 (game version 1.2.0683).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=beastsofbermuda \
  -e BEASTSOFBERMUDA_SERVER_NAME="My Bermuda Server" \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players join from the in-game dedicated server list (search for the server name).

## Required Ports

| Port  | Protocol | Variable                     | Description                                         |
| ----- | -------- | ---------------------------- | --------------------------------------------------- |
| 7777  | UDP      | `BEASTSOFBERMUDA_PORT`       | Game port (`-Port`). Advertised in the EOS session. |
| 27015 | UDP      | `BEASTSOFBERMUDA_QUERY_PORT` | Steam game server socket (`-QueryPort`).            |

Publish both with the same external and internal numbers. The server lists itself through Epic
Online Services sessions, not the Steam master server: the query port is bound but does not
answer A2S queries. The wiki asks for port 8888 too, but the current build binds nothing there.
It also listens on TCP 1985 (an undocumented RCON-like admin socket); do not publish it.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

`config/Game.ini` is rendered to `/game/LinuxServer/BeastsOfBermuda/Saved/Config/LinuxServer/Game.ini`
on every start (the server rewrites it on shutdown, so edit the variables, not the file).

| Variable                               | Default                           | Description                                                                 |
| -------------------------------------- | --------------------------------- | --------------------------------------------------------------------------- |
| `BEASTSOFBERMUDA_SERVER_NAME`          | `BipOps Beasts of Bermuda Server` | Server list name (`-SessionName`; spaces become `_`, shown as spaces).      |
| `BEASTSOFBERMUDA_PASSWORD`             | _(empty)_                         | `-ServerPassword`. No spaces. The server logs it as `<redacted>`.           |
| `BEASTSOFBERMUDA_MAP`                  | `Forest_Island`                   | `-MapName`: `Forest_Island`, `Ancestral_Plains`, `Rival_Shores`. Each map keeps its own save. |
| `BEASTSOFBERMUDA_GAME_MODE`            | `Life_Cycle`                      | `-GameMode` and `GameMode`: `Life_Cycle`, `Combat` or `Free_Roam`.          |
| `BEASTSOFBERMUDA_MAX_PLAYERS`          | `32`                              | `-NumPlayers`.                                                              |
| `BEASTSOFBERMUDA_ADMINS`               | _(empty)_                         | Comma-separated SteamID64s, added as `ServerAdmins` with rank `DefaultAdmin`. |
| `BEASTSOFBERMUDA_RESERVED_ADMIN_SLOTS` | `2`                               | `ReservedAdminSlots`.                                                       |
| `BEASTSOFBERMUDA_GROWTH_LIMIT`         | `100.0`                           | `GrowthLimit`.                                                              |
| `BEASTSOFBERMUDA_DISABLE_GLOBAL_CHAT`  | `false`                           | `bDisableGlobalChat`.                                                       |
| `BEASTSOFBERMUDA_HARD_GROUP_LIMITS`    | `false`                           | `bUseHardGroupLimits`.                                                      |
| `BEASTSOFBERMUDA_DISCORD_INVITE`       | _(unset)_                         | `DiscordLink`: only the invite key, e.g. `GZrhgrC`.                         |
| `BEASTSOFBERMUDA_AUTOSAVE_SECONDS`     | `60`                              | `AutosaveTime` (minimum 30). Also the most progress a stop can lose.        |
| `BEASTSOFBERMUDA_PORT`                 | `7777`                            | Game port.                                                                  |
| `BEASTSOFBERMUDA_QUERY_PORT`           | `27015`                           | Steam game server port.                                                     |
| `BEASTSOFBERMUDA_EXTRA_ARGS`           | _(empty)_                         | Extra launch arguments, appended as is.                                     |

The wiki also lists `Bloodbath` and `Test_Performance` maps; those are test/arena maps.

## Saves and Backups

- Saves: `/game/LinuxServer/BeastsOfBermuda/Saved/SaveGames/SERVER_<map>_*.sav` (entities, world
  items, player profiles, foliage, ...). On each start the server copies the current files to
  `SaveGames/Backups/<map>/<version>/<date>/` before loading them.
- The server autosaves every `BEASTSOFBERMUDA_AUTOSAVE_SECONDS`, also while empty (a save takes
  about 0.1 s in the background).
- **No save on stop.** On SIGTERM the server exits in about 2 seconds without writing the world,
  and its RCON is undocumented, so up to one autosave interval (60 s by default) of progress is
  lost when the server stops. Tested 2026-12-24: last autosave 08:52:32, stop 08:52:58, save
  files unchanged; the next start loaded the 08:52:32 save.
- Backups (`backupdir`) cover all of `/game/LinuxServer/BeastsOfBermuda/Saved`: saves, `Game.ini`
  and logs.

## Metrics

- Player count: `strategy: logregex` with a `count_pattern` on the server's own heartbeat,
  `Memory heartbeat: Uptime=5min Players=N ...`, printed once when the map is up and then every
  5 minutes. The count can lag a join or leave by up to 5 minutes.
- Ready: `Finished loading server data, game is now broadcasting online.`, about 15 to 30 seconds
  after launch.

## Resources

Measured on an empty server: peak RSS about 3.3 GB while the map loads, then 1.6 to 2.3 GB, and
about half a CPU core while idle (AI creatures keep ticking).
