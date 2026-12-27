# The Lord of the Rings: Return to Moria

Return to Moria dedicated server (Steam app 3349480, anonymous SteamCMD, about 4.4 GB, Windows
build run under distro Wine). No product key and no Steam login are needed (checked on
1.6.7.219072). The game itself is Steam app 2933130. Developer guide:
<https://www.returntomoria.com/news-updates/dedicated-server>

## Run

```sh
docker run -d --name moria \
  -e BIPOPS_GAMESERVER=returntomoria \
  -e S6_KILL_GRACETIME=6000 \
  -e MORIA_WORLD_NAME="My Moria World" \
  -e MORIA_PASSWORD=secret \
  -p 7777:7777/udp \
  -v moria-game:/game -v moria-backups:/backups \
  justmiles/bipops
```

The server advertises its own address and port to clients (`AdvertiseAddress=auto`, the public
IP it detects, and the listen port). Publish the port with the same number outside and inside, and
set `MORIA_PORT` if you change it. Two servers on one host need two different ports.

## Ports

| Port     | Variable     | Purpose                                  |
| -------- | ------------ | ---------------------------------------- |
| 7777/udp | `MORIA_PORT` | Game traffic (the only socket it binds) |

## Joining

- **Invite code:** the server prints it once it is hosting:
  `Started hosting the game. Invite code: D-XXXXXX-XXXXXX`. In the game: Join Other World, enter
  the code. The code stays the same across restarts (it comes from
  `Moria/Saved/Config/InviteSeed.cfg`, which is backed up). Treat it like a key: anyone who has
  it can join unless a password is set.
- **Direct:** Join Other World, Advanced, then the server address and port.

The console command `regenerateinvitecode` (not exposed) would change the code at the next
restart; deleting `InviteSeed.cfg` does the same.

## Settings

`start.sh` merges these into `MoriaServerConfig.ini` before every start. Values outside the
allowed list are replaced by the default, with a warning in the log. The password is written to
the file only: never on the command line, and the server does not print it.

| Variable               | Default              | Description                                                                                                                                 |
| ---------------------- | -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `MORIA_PORT`           | `7777`               | UDP listen port, also advertised to clients                                                                                                 |
| `MORIA_PASSWORD`       | _(empty)_            | Join password (case sensitive, blank = none)                                                                                                |
| `MORIA_WORLD_NAME`     | `BipOps Moria World` | World to load; if no save has that name, a new world is created with it. A new name starts a new world; the old one stays in the saves. |
| `MORIA_WORLD_FILENAME` | _(empty)_            | Load this save file (`MW_<id>` in `SaveGamesDedicated`, with or without `.sav`). Needed only when two worlds share a name. An unknown file is ignored (the server would shut down). |
| `MORIA_WORLD_TYPE`     | `campaign`           | `campaign` or `sandbox`. **New worlds only.**                                                                                               |
| `MORIA_SEED`           | `random`             | `random` or a number (up to 2147483647). **New worlds only.** The world seed the server reports is derived from it (12345 gives 10,013,764, every time). |
| `MORIA_RULES`          | _(empty)_            | Message shown to joining players (`MoriaServerRules.txt`); `\n` starts a new line. The server logs `Loaded the rules file` or `No server rules found`. |
| `MORIA_DIFFICULTY`     | `normal`             | `story`, `solo`, `normal`, `hard` or `custom`. Applied to the loaded world at every start (see below).                                      |

With `MORIA_DIFFICULTY=custom`, these set each category. The levels are `verylow`, `low`,
`default`, `high`, `veryhigh`, but not every category takes all of them:

| Variable                    | Category           | Levels            | Default   |
| --------------------------- | ------------------ | ----------------- | --------- |
| `MORIA_COMBAT_DIFFICULTY`   | CombatDifficulty   | verylow-veryhigh  | `default` |
| `MORIA_ENEMY_AGGRESSION`    | EnemyAggression    | low-veryhigh      | `high`    |
| `MORIA_SURVIVAL_DIFFICULTY` | SurvivalDifficulty | verylow-high      | `default` |
| `MORIA_MINING_DROPS`        | MiningDrops        | verylow-high      | `default` |
| `MORIA_WORLD_DROPS`         | WorldDrops         | verylow-high      | `default` |
| `MORIA_HORDE_FREQUENCY`     | HordeFrequency     | verylow-veryhigh  | `default` |
| `MORIA_SIEGE_FREQUENCY`     | SiegeFrequency     | verylow-veryhigh  | `default` |
| `MORIA_PATROL_FREQUENCY`    | PatrolFrequency    | verylow-veryhigh  | `default` |

The config's difficulty only counts when a world is created, and the save keeps its own. So once
the server is hosting, `start.sh` prints the world's difficulty (console `difficulty`), applies
the configured one with `setdifficulty` / `setcustomdifficulty`, and prints it again.

Not managed: `ServerFPS` and `LoadedAreaLimit` (`[Performance]`; an empty server pauses, so
their effect cannot be checked without players), `ListenAddress` (all interfaces),
`AdvertiseAddress` (`auto`) and the DLC lists (stock: every DLC on for new worlds). Max players
is fixed at 8 by the game.

## Permissions and rules

`MoriaServerPermissions.txt` (build and storage rights, blocked players; the server rewrites it
when someone is blocked in game) is never written by `start.sh`. `MoriaServerRules.txt` (the
message for joining players) is written from `MORIA_RULES` at every start. Like
`MoriaServerConfig.ini`, they live in
`Moria/Saved/Server/` and are symlinked into `/game`, where the server looks for them. When the
server replaces one of them (temp file and rename), `start.sh` moves the new file back into
`Server/` within a minute, at the stop, and at the next start.

## Data and backups

The backup dir is `/game/Moria/Saved`: `SaveGamesDedicated/` (worlds, `MW_<id>.sav`),
`Config/InviteSeed.cfg` (invite code), `Server/` (config, permissions, rules). `Logs/` and
`CrashReportClient/` are left out. The server keeps its last log as `Moria-backup-<time>.log`;
`start.sh` keeps five.

## Console

The server reads commands with `ReadConsoleInput`, which a pipe or a pty cannot feed under Wine
(`MorDedicatedServerConsole: Failed to read console: 'Invalid handle.'`; with no display at all
the server exits at once with `Failed to wait for input key`). With a display Wine gives it a real
console. `start.sh` runs a private Xvfb on `:96` (`usex: false`), and
`/usr/lib/bipops/winecon.exe` (source: `tools/winecon`) attaches to that console:

```sh
docker exec -u bipops moria bash -c 'export WINEPREFIX=/game/.wine WINEDEBUG=-all DISPLAY=:96;
  wine /usr/lib/bipops/winecon.exe send MoriaServer-Win64-Shipping.exe status'
```

The reply shows up in the container log: `start.sh` copies the console lines that are not in
`Moria.log` (world selection, the invite code line, command replies) to its output. Commands:
`help`, `status`, `players`, `difficulty`, `setdifficulty`, `setcustomdifficulty`, `kick`,
`block`, `unblock`, `renameworld`, `regenerateinvitecode`, `optionaldlclist`, `exit`.

## Stop and save

`exit` on the console saves the world (`.sav` written within a second) and closes the log
about 3 seconds later. SIGTERM kills the server without a save, and Ctrl+C (SIGINT) exits after
about a minute without saving. On stop, `start.sh` types `exit`, waits for `Log file closed`,
then ends Wine. Two things make that work through a container stop:

- the game starts with TERM blocked and HUP ignored (as V Rising);
- the wineserver catches SIGTERM and shuts down at once, killing every Wine process, so
  `start.sh` starts it first with the `noterm.so` shim (`tools/noterm`), which ignores TERM,
  HUP, INT and QUIT, and ends it with `wineserver -k` after the save.

Set `S6_KILL_GRACETIME=6000` (the stop takes about 4 seconds; the container stops as soon as the game has exited).

## Metrics

The ready line is the console's `Started hosting the game. Invite code: ...`. The player count
is not reported yet (`strategy: none`): `start.sh` polls the `players` command every minute and
logs `Players: N/8` when it changes, but only `0/8` has been seen. After a real join shows
`Players: 1/8` in the log, switch the metrics block to `strategy: logregex` (the pattern is
already in `.bip-ops.yaml`). Until then svc-metrics reports the boot phase from the ready line
without `server_ready`, so idle shutoff leaves the server alone.

## Notes

- About 1.3 GB of memory and a fraction of a core while idle with no players (the empty server
  pauses). First boot creates the world in about 2 minutes after the install.
- The server warns `Failed to verify the prepared hosted session ... invite code collision` after
  an unclean stop (the old session is still listed); it retries and hosts.
- The guide mentions loading hanging until a key is pressed in the console window. That did not
  happen here over repeated starts.
- `Status.json` in `Moria/Saved/Config` holds status, invite code, address, players and
  version while the server runs; it is not cleared when the server is killed.
- Mods are not supported.
