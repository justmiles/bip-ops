# Empyrion: Galactic Survival

Dedicated server for [Empyrion: Galactic Survival](https://store.steampowered.com/app/383120/)
(Steam app 530870, anonymous SteamCMD, Windows build run under distro Wine, about 18 GB
installed plus a 1.3 GB Wine prefix).

`start.sh` launches `DedicatedServer/EmpyrionDedicated.exe` directly (the
`EmpyrionLauncher.exe` is not needed) with a private Xvfb: the server needs a window
driver even with `-batchmode -nographics`. The dedicated server starts one
`EmpyrionPlayfieldServer.exe` process per loaded playfield (planet or space area) plus one
idle reserve process, and stops them itself on exit. `start.sh` kills anything left over, so
no playfield process outlives the server.

## Ports

| Port | Protocol | Use |
| ---- | -------- | --- |
| `EMPYRION_PORT` (30000) | UDP + TCP | Game port (players connect here) |
| `EMPYRION_PORT` + 1 | UDP | Steam query (A2S, server browser); always the game port + 1 |
| `EMPYRION_PORT` + 3 | TCP | Playfield servers to the dedicated server, loopback only |
| `EMPYRION_PORT` + 4 | TCP | Telnet console, used only by `start.sh`; never publish it |

All of them follow `EMPYRION_PORT`. Publish the game port and the query port with the same
numbers outside and inside: the server advertises them to the Steam server list. The
internal ones live inside the container, so two servers on one host do not clash.

## Settings

`start.sh` writes `/game/bipops-dedicated.yaml` from these variables at every start (passed
with `-dedicated`; nothing secret is on the command line or in the log).

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `EMPYRION_PORT` | `30000` | Game port; the query port is this + 1 |
| `EMPYRION_SERVER_NAME` | `BipOps Empyrion Server` | Name in the server browser |
| `EMPYRION_DESCRIPTION` | _(empty)_ | Server browser description (max 127 characters) |
| `EMPYRION_PASSWORD` | _(empty)_ | Join password (blank = none) |
| `EMPYRION_MAX_PLAYERS` | `8` | Player limit (1-64) |
| `EMPYRION_PUBLIC` | `true` | List in the server browser. With `false` the server also stops answering A2S; join by IP |
| `EMPYRION_WORLD_NAME` | `BipOpsWorld` | Save game folder (`Saves/Games/<name>`); a new name starts a new world (letters, digits, `-`, `_`) |
| `EMPYRION_SCENARIO` | `Default Multiplayer` | Scenario for a **new world only**; must ship in `Content/Scenarios` |
| `EMPYRION_SEED` | `1011345` | World seed, **new world only** |
| `EMPYRION_GAME_MODE` | `Survival` | `Survival` or `Creative`; applies at every start, also to an existing world |
| `EMPYRION_ADMIN_STEAMIDS` | _(empty)_ | SteamID64s (comma or space separated) added as Admin to `Saves/adminconfig.yaml`. Admins, moderators and bans set in game are kept |
| `EMPYRION_STOP_TIMEOUT` | `22` | Seconds the stop waits for `saveandexit` before killing the server |

World rules: `gameoptions.pl` writes these into every dataset of the world's
`gameoptions.yaml` at every start (a new world gets a staged copy before its first start).
Empty or `default` leaves the scenario's value.

| Variable | Values | Key |
| -------- | ------ | --- |
| `EMPYRION_ESCAPE_POD` | `Easy`, `Medium`, `Hard` | `DiffEscapePodContent` (starting gear: only matters for players who have not spawned yet) |
| `EMPYRION_PROGRESSION` | `Faster`, `Normal`, `Slower` | `DiffPlayerProgression` |
| `EMPYRION_DEGRADATION` | `Off`, `Low`, `Normal`, `High` | `DiffDegradationSpeed` |
| `EMPYRION_BACKPACK_DROP` | `DropEverything`, `DropBagOnly`, `DropNothing` | `DiffPlayerBackpackDrop` |
| `EMPYRION_ENEMY_STRENGTH` | `Easy`, `Medium`, `Hard` | `DiffAttackStrength` |
| `EMPYRION_ORE_AMOUNT` | `Rich`, `Normal`, `Poor` | `DiffAmountOfOre` (ore already generated on visited playfields keeps its amount) |
| `EMPYRION_MAX_STRUCTURES` | 10-1000 (0 = keep) | `MaxStructures` per playfield |

Check them on a running server: the console's `diffs` lists the difficulty values, and
A2S_RULES on the query port shows `MaxStructures`, `MaxPlayers`, `PasswordNeeded`, `GameModeId`
(1 Survival, 2 Creative) and `ServerInfo` (the description).

Scenarios that ship with the server and suit a dedicated server: `Default Multiplayer`,
`Default Akua-Omicron`, `Default Creative`, `Invader vs Defender - Conflict of Cygnus`. `Default
Random` is meant for single player and co-op, `Rise of the Dark Faction` needs the DLC on every
client, and the rest are single-player. Workshop scenarios and mods are not supported.

Easy Anti-Cheat is off (`EACActive: false`); the guides say it does not work under Wine.
(The server's EAC session does start under Wine, but client checks were not tested.) The server
does not require EAC from players. Not yet confirmed with a real client: whether a client with
EAC enabled in Options > Misc can join; if a join is refused, turn EAC off there.

## Saving and stopping

The world autosaves while it runs. On stop, `start.sh` sends `saveandexit 0` over the telnet
console (loopback only, a random password made at each start, never logged). The server
saves every playfield and exits; an empty world takes about 2 seconds and the whole stop about
6. The server and its playfield servers start with SIGTERM blocked and SIGHUP ignored, because
a signal would kill them without a save. The catalog gives the container 15 seconds of stop grace
(`S6_KILL_GRACETIME=15000`); the stop hook moves on once the log says `Done cleaning up`, so a
stop takes about 17-20 seconds, under Nomad's 30 second limit (JUST-391).

A stop in the first ~30 seconds after a start does not save. While a playfield server is still
booting, Empyrion refuses `saveandexit` ("Cannot exit now because a new playfield server is
currently starting"), so the hook keeps retrying until the grace runs out and the server is
killed. Nothing is lost: the world has not changed since it loaded. This needs no fix.

## Metrics

Off for now (`strategy: none`): no player count and no ready signal, so idle shutoff
leaves the server alone. It is switched on after a real client joins.

The dedicated server logs a status line every minute, `INFO: Uptime=... players= N pfs=...`,
and the config keeps a `logregex.count_pattern` for it (works with `EMPYRION_PUBLIC=false`
too) and a ready pattern (`New reserve PfServer (PID n) ready`, the first reserve playfield
server). Our own server (v1.21, build 5264) has only shown `players= 0`. Public logs searched
2026-12-27 (Steam and empyriononline.com threads, v1.5 to v1.19) show only `players= 0` too,
except one line from v1.19.2 (build 5150) with a client connected that the poster shortened:
`INFO: Uptime=00h00m 60,339 ... heap= 442MB ... players= 1 ... nwqueue=Net:0/1`
([Steam thread](https://steamcommunity.com/app/383120/discussions/0/5715697457577338376/)).
That supports the pattern but is not a verbatim line, so it is not proof.

To switch it on: join with a real client, check the server log (Loki) for a status line
with `players= 1` that `count_pattern` matches, add it to
`svc-metrics/logregex_empyrion_test.go`, then set `strategy: logregex` and release.

## Backups

`backupdir` is `/game/Saves`: the worlds (`Games/`), `adminconfig.yaml` and `Blueprints/`.
The client cache (`Cache/`) is excluded.

## Memory

Measured idle (no players): about 2.2 GB (dedicated server 0.9 GB, the idle reserve playfield
server 1.1 GB, Wine and Xvfb 0.2 GB). Every playfield with players in it is another
process of 1-2 GB (developer and community guidance), so plan memory by the number of
playfields players spread across, not by the idle figure.

## Run

```sh
docker run -d --name empyrion \
  -p 30000:30000/udp -p 30000:30000/tcp -p 30001:30001/udp \
  -v empyrion-game:/game -v empyrion-backups:/backups \
  -e BIPOPS_GAMESERVER=empyrion -e S6_KILL_GRACETIME=25000 \
  -e EMPYRION_SERVER_NAME="My Empyrion Server" -e EMPYRION_PASSWORD=secret \
  justmiles/bipops
```
