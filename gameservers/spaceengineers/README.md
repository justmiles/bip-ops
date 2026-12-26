# Space Engineers

Space Engineers dedicated server (the first game, not Space Engineers 2). Steam app 298740,
anonymous SteamCMD with the platform forced to Windows (~8.3 GB), run headless under distro Wine
with its Mono runtime. The game is app 244850.

## Run

```sh
docker run -d --name spaceengineers \
  -e BIPOPS_GAMESERVER=spaceengineers \
  -e S6_KILL_GRACETIME=10000 \
  -e SE_SERVER_NAME="My Space Engineers Server" \
  -e SE_PASSWORD=secret \
  -e SE_ADMIN_STEAMIDS=76561197960287930 \
  -p 27016:27016/udp \
  -v se-game:/game -v se-backups:/backups \
  justmiles/bipops
```

The port is advertised to the Steam server list: publish it with the same number outside and
inside, and set `SE_PORT` if you change it.

## Ports

| Port      | Variable  | Purpose                                                     |
| --------- | --------- | ----------------------------------------------------------- |
| 27016/udp | `SE_PORT` | Game traffic and Steam query (A2S, used for the player count) |

The server's remote API (normally TCP 8080) is turned off. `SteamPort` (8766) in the config binds
nothing.

## Settings

`se-config.pl` writes `SpaceEngineers-Dedicated.cfg` from these variables at every start. A bad
value prints a warning and falls back to the default.

**Where each setting lives.** The `.cfg` is read at every start, but its session settings are only
used when a new world is created. An existing world takes its session settings and mod list from
its own `Saves/<world>/Sandbox_config.sbc`, so `start.sh` also writes the managed session keys
(marked "world" below) into that file before every start. Changes in the panel therefore apply to
an existing world on the next start, without a reset. In-game admin changes to those keys are
overwritten at the next start; other world settings are left as saved.

| Variable                   | Default                         | Applies    | Description |
| -------------------------- | ------------------------------- | ---------- | ----------- |
| `SE_SERVER_NAME`           | `BipOps Space Engineers Server` | every start | Name in the server list |
| `SE_WORLD_NAME`            | `BipOps World`                  | every start | World to load; also its folder under `Saves/`. A new name starts a new world (the old one stays in `Saves/`). Letters, digits, spaces, `.`, `-`, `_` |
| `SE_SCENARIO`              | `Star System`                   | new world only | Starting world: a folder in `Content/CustomWorlds` (`Star System`, `Earth Planet`, `Mars Planet`, `Alien Planet`, `Moon Base`, `Empty World`, `Lone Survivor`, `Crashed Red Ship`, ...) |
| `SE_PASSWORD`              | _(empty)_                       | every start | Join password. Stored only as a salted PBKDF2 hash in the `.cfg`, never logged |
| `SE_ADMIN_STEAMIDS`        | _(empty)_                       | every start | Admins: SteamID64s, comma or space separated |
| `SE_STEAM_GROUP_ID`        | `0`                             | every start | Steam group id; members see the server first |
| `SE_DESCRIPTION`           | _(empty)_                       | every start | Server description |
| `SE_MOTD`                  | _(empty)_                       | every start | Message of the day |
| `SE_MAX_PLAYERS`           | `8`                             | world      | Player limit (2-64) |
| `SE_GAME_MODE`             | `survival`                      | world      | `survival` or `creative` |
| `SE_AUTOSAVE_MINUTES`      | `5`                             | world      | Autosave interval in minutes |
| `SE_WORLD_SIZE_KM`         | `0`                             | world      | World size limit in km, `0` = unlimited |
| `SE_BLOCK_LIMITS`          | `none`                          | world      | `none`, `global`, `per_faction` or `per_player` |
| `SE_TOTAL_PCU`             | `600000`                        | world      | PCU limit when block limits are on |
| `SE_MAX_BLOCKS_PER_PLAYER` | `100000`                        | world      | Block limit per player when block limits are on |
| `SE_MAX_GRID_SIZE`         | `50000`                         | world      | Block limit per grid |
| `SE_INVENTORY_MULTIPLIER`  | `3`                             | world      | Inventory size multiplier (1-100) |
| `SE_REFINERY_SPEED`        | `3`                             | world      | Refinery speed multiplier (1-100) |
| `SE_ASSEMBLER_SPEED`       | `3`                             | world      | Assembler speed multiplier (1-100) |
| `SE_MODS`                  | _(empty)_                       | world      | Steam Workshop mod ids (or URLs), comma or space separated. Empty leaves the world's mod list as it is; `none` clears it |

Bans and reserved slots set in game are written to the `.cfg` by the server and kept across
restarts.

### Workshop mods

The server downloads the mods listed in the world through its anonymous Steam game server login,
no account needed (tested with mod 3854873180: downloaded in 3 s and its script ran). A new world
gets `SE_MODS` through a staged copy of the scenario in `/game/se-premade`, which is removed once
the world exists. Downloads go to `se-data/content/`, which is not backed up.

### Network type

Steam only. The EOS (console crossplay) network type is not offered: it cannot use Workshop mods
and was not tested.

## First start

On an empty volume: SteamCMD install (~3.5 minutes for 8.3 GB), then a one-time Wine prefix setup
(`wineboot` plus `winetricks vcrun2019`, about 2 minutes, kept in `/game/.wine`), then world creation
(about 30 seconds). The server needs the Visual C++ 2015-2019 x64 runtime and exits without it; the
.NET Framework 4.8 that community images install is not needed, Wine's Mono runs it (including
in-game and mod scripts). The prefix setup is repeated if it was interrupted and the start fails with
an error if the runtime is still missing.

The server reports `Computer does not meet minimum requirements, forcing Experimental mode` when
the host CPU clock is below 3.2 GHz, it sees fewer than 3 cores, or less than 6 GB of memory. The
world then runs in Experimental mode (shown in the server list); play is not otherwise limited.

## Stop and save

Wine turns SIGINT into a console Ctrl+C, which the server handles as a clean exit that saves the
world ("Autosave in unload") in about a second. SIGTERM would kill it without a save, so the server
starts with TERM blocked and HUP ignored, and `start.sh` sends it INT on stop (the same pattern as
`gameservers/vrising`). Give the container a `S6_KILL_GRACETIME` of 10000 so a large world has time
to save.

## Backups

`backupdir` is `/game/se-data` (the `.cfg` and `Saves/`). Mod downloads, caches and server logs are
excluded. The server also keeps its own last 5 saves in `Saves/<world>/Backup/`.

## Metrics

`strategy: a2s` on the game port (the player count from A2S). Ready when the log prints
`Game ready...`.
