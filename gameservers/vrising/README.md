# V Rising

V Rising dedicated server (Steam app 1829350, anonymous SteamCMD, Windows build run under distro
Wine on the container's Xvfb). Official instructions:
<https://github.com/StunlockStudios/vrising-dedicated-server-instructions>

## Run

```sh
docker run -d --name vrising \
  -e BIPOPS_GAMESERVER=vrising \
  -e S6_KILL_GRACETIME=10000 \
  -e VR_NAME="My V Rising Server" \
  -e VR_PASSWORD=secret \
  -e VR_PRESET=StandardPvE \
  -p 27015:27015/udp -p 27016:27016/udp \
  -v vrising-game:/game -v vrising-backups:/backups \
  justmiles/bipops
```

Both ports are advertised to the server list: publish them with the same numbers outside and
inside, and set `VR_GAME_PORT`/`VR_QUERY_PORT` if you change them.

## Ports

| Port      | Variable        | Purpose                                     |
| --------- | --------------- | ------------------------------------------- |
| 27015/udp | `VR_GAME_PORT`  | Game traffic                                |
| 27016/udp | `VR_QUERY_PORT` | Steam query (A2S, used for the player count) |

## Settings

The server reads `VR_*` variables itself; they override `ServerHostSettings.json`. `start.sh`
checks them and fills in the defaults below.

| Variable                  | Default                  | Description                                                                                                                   |
| ------------------------- | ------------------------ | ----------------------------------------------------------------------------------------------------------------------------- |
| `VR_NAME`                 | `BipOps V Rising Server` | Server name in the server list                                                                                                |
| `VR_DESCRIPTION`          | _(empty)_                | Server description                                                                                                            |
| `VR_PASSWORD`             | _(empty)_                | Join password (blank = none). Masked in the log.                                                                              |
| `VR_MAX_USERS`            | `10`                     | Player slots (1-40)                                                                                                           |
| `VR_MAX_ADMINS`           | `4`                      | Extra slots admins can use when the server is full                                                                            |
| `VR_PRESET`               | _(none)_                 | Game settings preset, a file name from `VRisingServer_Data/StreamingAssets/GameSettingPresets` (e.g. `StandardPvE`, `StandardPvP`, `DuoPvP`, `Level50PvE`) |
| `VR_DIFFICULTY_PRESET`    | _(none)_                 | `Difficulty_Easy`, `Difficulty_Normal` or `Difficulty_Brutal`                                                                 |
| `VR_SAVE_NAME`            | `world1`                 | World folder under `Saves/v4/`; a new name starts a new world (letters, digits, `-`, `_`)                                     |
| `VR_SAVE_INTERVAL`        | `120`                    | Seconds between autosaves (30-3600)                                                                                           |
| `VR_SAVE_COUNT`           | `20`                     | Autosaves to keep                                                                                                             |
| `VR_LIST_ON_STEAM`        | `true`                   | List on Steam. With `false` the server does not answer A2S, so the player count and ready signal never arrive.               |
| `VR_LIST_ON_EOS`          | `true`                   | List on Epic Online Services (in-game browser, crossplay)                                                                     |
| `VR_LOWER_FPS_WHEN_EMPTY` | `true`                   | Lower the tick rate while nobody is online                                                                                    |
| `VRISING_ADMIN_STEAMIDS`  | _(empty)_                | Comma or space separated SteamID64s added to `Settings/adminlist.txt`. Lines already there are kept.                         |

The game settings preset is loaded on every start (`Loaded ServerGameSettings from Preset: ...`),
so changing it applies to the existing world at the next start.

Other host settings (`VR_SECURE`, `VR_FPS`, `VR_RESET_DAYS_INTERVAL`, ...) work as documented
upstream. RCON is turned off. Game settings beyond the presets can go in
`/game/save-data/Settings/ServerGameSettings.json` (an override file with only the keys you change).

## Admins

Add SteamID64s to `VRISING_ADMIN_STEAMIDS` or to `/game/save-data/Settings/adminlist.txt` (one per
line, read without a restart). In game: enable the console in Options, open it with `~` and run
`adminauth`.

## Data and backups

`-persistentDataPath` is `/game/save-data`: `Saves/v4/<save name>/` holds the autosaves
(`AutoSave_N.save.gz`) and `Settings/` holds the settings overrides and admin and ban lists.
That folder is the backup dir. Logs go to `/game/logs` (outside the backup); the previous run's
log is kept as `VRisingServer.prev.log`.

## Notes

- The server needs a window driver even in batch mode. Without X it exits with code 1 right after
  `Failed to create batch mode window`. `start.sh` runs its own Xvfb on `:97` (`usex: false`)
  so the display stays up until the stop save is done; the container's `svc-x11` is stopped by
  s6 before that.
- **Saving on stop:** the server saves on Ctrl+C (`SaveOnExit() - Saving the world on exit!`),
  which Wine raises for SIGINT. SIGTERM and SIGHUP kill it without a save. `start.sh` starts the
  server with TERM blocked and HUP ignored, and its TERM trap sends SIGINT. The save lands 2-4
  seconds after a `docker stop` and the process exits about 5 seconds after it, so set
  `S6_KILL_GRACETIME=10000` (s6's default 3 seconds is too short). Autosaves (every
  `VR_SAVE_INTERVAL` seconds) cover a crash.
- First start installs about 1.9 GB and takes about 3 minutes to load the world. The ready line is
  `[Server] Startup Completed - Disabling Scene Loading Systems`.
- Without AVX the Burst library crashes the server; `start.sh` disables it on such CPUs.
- The server prints its full host settings at boot, password fields included. `start.sh` masks
  every `"...Password": "..."` value before the log reaches stdout.
