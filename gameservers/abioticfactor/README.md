# Abiotic Factor

This directory contains the configuration and scripts for running an Abiotic Factor dedicated
server using BipOps.

The server is the "Abiotic Factor Dedicated Server" Steam tool (app 2857200, anonymous
SteamCMD). It ships only as a Windows Unreal Engine 5 build
(`AbioticFactor/Binaries/Win64/AbioticFactorServer-Win64-Shipping.exe`), so it runs under the
distro Wine. It needs no X server (`usex: false`); the Pelican egg's virtual display is not
required. The install is about 3.1 GB plus a small Wine prefix in `/game/.wine`.

Official documentation: <https://github.com/DFJacob/AbioticFactorDedicatedServer/wiki>

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=abioticfactor \
  -e ABIOTICFACTOR_SERVER_NAME="My Abiotic Factor Server" \
  -e ABIOTICFACTOR_SERVER_PASSWORD=changeme \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players join from the in-game server browser (search for the server name) or with the
session short code. The short code is printed in the log on every start
(`LogAbiotic: Warning: Session short code: XXXXX`) and changes on each start.

## Required Ports

| Port  | Protocol | Variable                   | Description                              |
| ----- | -------- | -------------------------- | ---------------------------------------- |
| 7777  | UDP      | `ABIOTICFACTOR_PORT`       | Game port (`-PORT`).                     |
| 27015 | UDP      | `ABIOTICFACTOR_QUERY_PORT` | Steam query port (`-QUERYPORT`), A2S.    |

Both ports are advertised (Steam and the EOS session's `GamePort`), so publish them with the same
external and internal numbers.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

Everything is passed as launch options; no config file is rendered.

| Variable                          | Default                         | Description                                                                 |
| --------------------------------- | ------------------------------- | --------------------------------------------------------------------------- |
| `ABIOTICFACTOR_SERVER_NAME`       | `BipOps Abiotic Factor Server`  | Name in the server browser (`-SteamServerName`).                            |
| `ABIOTICFACTOR_SERVER_PASSWORD`   | _(empty)_                       | Password to join (`-ServerPassword`). Masked in the log stream.             |
| `ABIOTICFACTOR_ADMIN_PASSWORD`    | _(empty)_                       | Typing it in game makes a player admin (`-AdminPassword`); empty disables it. Works for console players too. Masked in the log stream. |
| `ABIOTICFACTOR_ADMIN_STEAMIDS`    | _(empty)_                       | Comma-separated SteamID64s added as `Moderator=` lines to `Admin.ini`. Steam players only. Existing lines are kept. |
| `ABIOTICFACTOR_MAX_PLAYERS`       | `6`                             | `-MaxServerPlayers`, 1-24. Above 6, players get a warning before joining (developer recommendation). |
| `ABIOTICFACTOR_WORLD_NAME`        | `Cascade`                       | `-WorldSaveName`: world folder under `SaveGames/Server/Worlds/`. Letters, digits, `-`, `_`. |
| `ABIOTICFACTOR_PLATFORM_LIMITED`  | _(empty: crossplay)_            | `-PlatformLimited`: `PC`, `Playstation` or `Xbox` to disable crossplay.     |
| `ABIOTICFACTOR_PORT`              | `7777`                          | Game port (`-PORT`).                                                        |
| `ABIOTICFACTOR_QUERY_PORT`        | `27015`                         | Steam query port (`-QUERYPORT`).                                            |
| `ABIOTICFACTOR_EXTRA_ARGS`        | _(empty)_                       | Extra launch options, e.g. `-Mods=... -ModioToken=...`.                     |

Gameplay settings (difficulty, hardcore, loot respawn and so on) live in
`SaveGames/Server/Worlds/<world>/SandboxSettings.ini`, which the game creates per world. BipOps
does not manage that file; edit it while the server is stopped. See the wiki page
"Technical - Sandbox Options".

`-NOSTEAM` must not be used (official warning). `-NoAsyncLoadingThread` is not passed; the
server runs fine without it.

## Saves and Backups

- World: `/game/AbioticFactor/Saved/SaveGames/Server/Worlds/<world>/WorldSave_*.sav`, admins in
  `SaveGames/Server/Admin.ini`. The world folder is created by the first autosave.
- **Autosave every 5 minutes**, also with nobody online. Log line:
  `LogSaveWorld: Display: Finished autosaving`.
- **No save on stop.** Under Wine the server exits at once on SIGTERM or SIGINT without saving,
  and it has no console or RCON to request a save (the binary contains an undocumented HTTPS
  remote console, disabled by default and not used here). A stop loses up to 5 minutes of
  progress. Tested 2026-12-24 on game version 1.6.0.33428.
- Backups (`backupdir`) cover `/game/AbioticFactor/Saved` (SaveGames and Config) and exclude
  `Logs/`, `Crashes/` and the `mod.io/` download cache.

## Logs

`start.sh` sends the server's stdout to `/dev/null` and follows `Saved/Logs/AbioticFactor.log`
instead. The filter masks `-ServerPassword=` and `-AdminPassword=` in the logged command line and
drops two noisy EOS blocks (session attribute dumps and `TickTracker Tick is delayed`).

## Metrics

- Player count: Steam A2S on the query port (`strategy: a2s`).
- Ready: the first A2S reply, about 10 seconds after the map loads.

## Resource Use (measured 2026-12-24, empty server)

About 1.1-1.2 GB of memory and 10-20% of one CPU core while idle; boot takes about a minute
after the files are installed.
