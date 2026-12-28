# Night of the Dead

Night of the Dead dedicated server (Steam app 1420710, anonymous SteamCMD, about 7.3 GB, Windows
build run under distro Wine). The game itself is Steam app 1377380. UE5; the server lists itself
through Epic Online Services (EOS). Checked on 2026-12-28 on build 20201504 (EOS product version
v.1.2.0.0, JUST-108).

## Run

```sh
docker run -d --name nightofthedead \
  -e BIPOPS_GAMESERVER=nightofthedead \
  -e NOTD_SERVER_NAME="My Night of the Dead Server" \
  -e NOTD_SERVER_PASSWORD=secret \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v notd-game:/game -v notd-backups:/backups \
  justmiles/bipops
```

The server advertises its public IP and game port in its EOS session, so publish each port with
the same number outside and inside, and set the matching variable if you change one. Two servers
on one host need different numbers for both ports.

## Ports

| Port      | Variable          | Purpose |
| --------- | ----------------- | ------- |
| 7777/udp  | `NOTD_PORT`       | Game port (`-Port`), advertised in the EOS session |
| 27015/udp | `NOTD_QUERY_PORT` | Steam query port (`-QueryPort`); bound by the Steam game server API, no A2S reply |

Measured on build 20201504: the server binds UDP on these two ports only. The EOS SDK logs
"Using Port Range 7777-7876 for P2P traffic", its default P2P range; nothing binds there.

## Settings

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `NOTD_SERVER_NAME` | `BipOps Night of the Dead` | Server list name (up to 63 characters) |
| `NOTD_SERVER_PASSWORD` | (none) | Join password |
| `NOTD_ADMIN_PASSWORD` | (generated) | In-game admin password (`IngameAdminPassword`). The stock file holds a public placeholder, so when unset a random one is generated once and kept in `/game/.notd-admin-password.generated` |
| `NOTD_MAX_PLAYERS` | `16` | Player slots, 1-16 (the stock file's value is 16) |
| `NOTD_WORLD_NAME` | `bipops` | Save name (`SaveName`; letters, digits, `-`, `_`, up to 32). A new name starts a new world; the old one stays in `LF/Saved/SaveGames` |
| `NOTD_AUTOSAVE_HOURS` | `1` | Autosave interval in in-game hours (`SaveIntervalHour`, 1-24); one in-game hour is 5 real minutes |
| `NOTD_WAVES` | `true` | Blood-moon zombie waves (`NoWave` = 0) |
| `NOTD_MAX_WAVE_ZOMBIES` | `200` | Wave zombie limit (`MaxWaveSpawnCount`): 50, 100, 200, 400, 800 or 2000 |
| `NOTD_FRIENDLY_FIRE` | `false` | Players can hurt each other (`NoTeamKill` = 0) |
| `NOTD_ZOMBIE_RESPAWN` | `true` | World zombies respawn (`NoZombieRespawn` = 0) |
| `NOTD_DROP_ITEMS_ON_EXIT` | `false` | A player who leaves drops their items (`DropItemsOnExit`) |
| `NOTD_BUILDING_DECAY` | `false` | Buildings decay after 5 days without their owner (`UsePlayerBuildingCorrode`) |

`start.sh` rebuilds `LF/Saved/Config/ServerSettings.ini` at every start from the stock
`ServerSettings.ini` the install ships (the game's own `StartServer.bat` copies it over the same
way) and sets the keys above. The message of the day is set blank (the stock text is a placeholder).
Passwords are only in that file (mode 600), never on the command line, and the server never logs
them, not even with VeryVerbose EOS logging; `start.sh` masks them in its output anyway.

What was checked on a running server: the world name in the log (`New Current Save Game Set:
<name>`); waves, wave limit, friendly fire, zombie respawn, drop on exit and building decay in the
values the server logs at start (`ALFGameModeBase::ApplyGameSettings ... NoWave : 1.0`). Server
name, password, admin password and slots go into the EOS session and to clients only, so they
are not visible without a game client.

Not offered: **Difficulty** and the `[GameSettings/Basic|Advanced|Detail]` values. The stock file
says these apply only with `Difficulty=Custom`, but the server logs the same custom values under
every preset (Peaceful, Normal, Hard and Custom all printed `ZombieDamage : 0.45` for the stock
value 25, and 1.5 for 100), so the log cannot show which one the game uses. Check with a client
before offering them. Mods are left out.

## Readiness and players

Ready is `Start Session Complete` (after every map level is loaded and the dedicated EOS session is
created), about 20 s after launch on a warm disk.

The Steam game server API starts (`start.sh` copies `steamclient64.dll`, `tier0_s64.dll` and
`vstdlib_s64.dll` from `/game` next to the server exe, and sets `SteamAppId=1377380`; without the
copies it logs "Steam Dedicated Server API failed to initialize"), but the query port never answers
A2S: the game lists servers through EOS. The log prints `Players Num : N` every 10 minutes (after `Check All Players
Sanctions`), seen only with 0 players so far. The metrics block stays `strategy: none` (ready from
the log, no `server_ready`, so idle shutoff stays off) until a real join shows the count; then
switch to `logregex` with `count_pattern: "Players Num : ([0-9]+)"`.

## Saving and stop

The world is in `LF/Saved/SaveGames/<world name>` (backupdir `LF/Saved`, without `Logs/`,
`PersistentDownloadDir/` and `Crashes/`). An empty server writes no save at all: no save folder
appeared after 30+ minutes idle with a 1-hour (5-minute) autosave, and the empty server barely
ticks. So a save on stop could not be proven without a player.

On stop, `start.sh` sends the server a console Ctrl+C (SIGINT). With a real console the server
logs `Engine exit requested (reason: ConsoleCtrl RequestExit)`, tears the world down and closes its
log in about 2 s. Wine only creates a console when there is a display, so `start.sh` runs a private
Xvfb for it; without one, the same SIGINT kills the server on the spot. The console ignores typed
commands (shipping build), so there is no save command. The server, its Xvfb and the noterm
wineserver start with TERM blocked so the container stop does not kill them first.

Until a stop save is shown with a player, count on the autosave: `NOTD_AUTOSAVE_HOURS=1` (the
default) saves every 5 real minutes, so a stop or crash can lose up to 5 minutes of play.

## Wine notes

- Headless works: the server needs no display to run; the private Xvfb is only for the console.
- `winegstreamer`, `mscoree` and `mshtml` are disabled (as for PixARK).
- On exit the server sends a crash-reporter envelope to Sentry (`LogSentrySdk`), harmless.
