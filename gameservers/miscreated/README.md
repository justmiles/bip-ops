# Miscreated

Miscreated dedicated server (Steam app 302200, anonymous SteamCMD, about 4.3 GB, Windows build run
under GE-Proton's Wine). The game itself is Steam app 299740. CryEngine; the server lists itself in
the Steam server list and keeps its world in one SQLite file. Checked on 2026-12-28 on version
1.0.1.2043 (build 24440351, built 2026-07-21, the same version as the client; JUST-111).

## Run

```sh
docker run -d --name miscreated \
  -e BIPOPS_GAMESERVER=miscreated \
  -e MISCREATED_SERVER_NAME="My Miscreated Server" \
  -e MISCREATED_SERVER_PASSWORD=secret \
  -p 64090:64090/udp -p 64092:64092/udp -p 64093:64093/udp \
  -v miscreated-game:/game -v miscreated-backups:/backups \
  justmiles/bipops
```

Every port follows the game port, and the server advertises the game port in the Steam list, so
publish each one with the same number outside and inside. Two servers on one host need game ports
at least 5 apart.

## Ports

| Port | Variable | Purpose |
| ---- | -------- | ------- |
| 64090/udp (port) | `MISCREATED_PORT` | Game port (`-sv_port`), advertised in the Steam list |
| 64092/udp (port + 2) | `MISCREATED_QUERY_PORT` | Steam query port (A2S, server browser). Always the game port + 2; the variable is only checked against it |
| 64093/udp (port + 3) | | VoIP plugin (in-game voice) |
| 64094/tcp (port + 4) | | Remote console (HTTP XML-RPC). Keep it private: do not publish it |

Measured on 1.0.1.2043: the server binds UDP on port, +2 and +3, and TCP on +4. It logs a "steam
port" of port + 1 but binds nothing there.

## Settings

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `MISCREATED_SERVER_NAME` | `BipOps Miscreated` | Server list name (up to 63 characters; `"` and `\` are removed) |
| `MISCREATED_SERVER_PASSWORD` | (none) | Join password (`sv_password`) |
| `MISCREATED_MAX_PLAYERS` | `50` | Player slots, 1-100 (`+sv_maxplayers`) |
| `MISCREATED_RESTART_HOURS` | `24` | Hours until the server's own restart (`sv_maxuptime`), 1-24 |
| `MISCREATED_BASES` | `1` | Base building: `1` in the allowed zones, `0` none (`g_gameRules_bases`; "everywhere" needs an official whitelist) |
| `MISCREATED_CAMERA` | `0` | `0` first and third person, `1` first person only, `2` third person only in vehicles (`g_gameRules_Camera`) |
| `MISCREATED_DAY_SPEED` | `1` | Speed of the time of day, 0.1-20 (`wm_timeScale`) |
| `MISCREATED_NIGHT_SPEED` | `4` | How much faster night passes than day, 0.1-20 (`wm_timeScaleNight`) |
| `MISCREATED_AI_PERCENT` | `33` | Share of AI spawn points in use, 0-90 (`asm_percent`) |
| `MISCREATED_AI_MULTIPLIER` | `1` | Multiplier on the AI spawn maximum, 1-5 (`asm_maxMultiplier`) |
| `MISCREATED_LOOT_PERCENT` | `20` | Share of item spawn points with loot, 0-90 (`ism_percent`) |
| `MISCREATED_HUNGER_THIRST_SPEED` | `1` | Multiplier on food and water decay, 0-5 (scales the four `g_playerFoodDecay*` / `g_playerWaterDecay*` defaults) |
| `MISCREATED_CRAFTING_SPEED` | `1` | Crafting speed multiplier, 0.1-10 (`g_craftingSpeedMultiplier`) |
| `MISCREATED_INFINITE_STAMINA` | `false` | Infinite stamina (`g_playerInfiniteStamina`) |
| `MISCREATED_PING_LIMIT` | `1000` | Highest ping before a kick, 0 = off (`g_pinglimit`) |

`start.sh` writes `hosting.cfg` (mode 600) at every start; `system.cfg` and `dedicated.cfg` stay
stock. Every value above was read back over the remote console on a running server (the console
prints `<cvar> = <value>`), and the server name and slots in the A2S reply. `start.sh` validates
each value and falls back to the default with a warning.

Not offered: `sv_motd` and `wm_disable` (weather off). This build ignores both, from `hosting.cfg`
and from the console (they read back empty and 0). Workshop mods and the whitelist
(`-mis_whitelist`) are left out; a join password covers private servers.

The join password is `sv_password` (it reads back over the console). A2S still reports the server as
public with a password set, so whether the game client asks for it was not checked without a client.

## Remote console

The console (`+http_startserver`, port + 4, HTTP POST of XML-RPC to `/rpc2`) logs in with a
challenge: `challenge` returns the server uptime as text, and `authenticate` takes
`md5(<uptime>:<password>)` in hex. Each command is then a method name (`status`, `sv_say <text>`,
any cvar to read or `<cvar> <value>` to set). It accepts an **empty** password, so `start.sh` sets a
random one at every launch in `hosting.cfg` and in `/game/.miscreated-console-password` (mode 600),
and masks it in the log. The server logs every console command with its arguments. `shutdown` and
`help` are refused ("[Whitelist] Invalid command").

## World, saving and backups

The world (players, bases, items, vehicles) is `/game/miscreated.db`, a SQLite file in rollback
journal mode. On an empty server it was committed at boot, then (after about 7 minutes) once a
minute for the rest of a 40-minute run, with a transaction open in between. The server also keeps
its own last 5 copies of the database in `DatabaseBackups/`, one per start.

A copy taken while the server writes can be damaged, and SQLite on Linux cannot see the file
locks the server takes under Wine (opening the live file from Linux could even "recover" a journal
the server is still writing). So the backups never read the live file: every minute, and after the
server exits, `start.sh` copies the database and its journal into a temporary folder, keeps the copy
only when neither file changed during the copy, opens the copy with SQLite (which rolls back an
unfinished transaction from the copied journal, as after a crash) and keeps it only if
`PRAGMA integrity_check` says `ok` (`save-check.py`). The verified copy goes to
`/game/bipops-save/miscreated.db`, the backupdir.

Restore: when the copy in `bipops-save` differs from the one `start.sh` wrote last (checksum in
`/game/.bipops-save.sum`), it came from a restore, and the next launch puts it in place as the live
world (after an integrity check). The world it replaces goes to `/game/.world-before-restore/`.

## Stopping

There is no quick clean exit. The server ignores a console Ctrl+C (with or without a console
window), the remote console has no save command and refuses `shutdown`, and `do_shutdown` saves only
after a 45 s countdown (kick everyone), then 30 s more ("Shutting down server", final commit,
"Forced Shutdown"), 75 s in all, too long for the 30 s stop. So a stop ends the server process. The
last commit survives and SQLite rolls back the open transaction at the next start, as after a crash.
A stop can lose what happened since the last commit (about a minute on the empty test server,
up to about 7 minutes right after a start). A stop takes about 1 s (game ended, world copy, stop
backup).

## Restarts

The server restarts itself after `sv_maxuptime` hours. Seen on a test with the limit set over the
console: `Restarting in 3 minutes`, `@restarting_one_minute`, `Kicking all players and deregistering
from Steam`, 30 s later `Shutting down server` (the final commit) and `Forced Shutdown`, then the
process exits with code 0 about 20 s later. It looks for a `restart.bat`, which the install does not
ship. The `start.sh` loop takes a world copy and starts it again on the same world: ready again
45 s after the exit. It gives up (and the container stops) after 3 exits within 5 minutes of a
launch. Setting `sv_maxuptime` below the current uptime over the console does nothing (the countdown
goes negative): the warnings are what trigger the restart.

## Resources

Measured on an empty server: 3.9 GB of memory once the island is loaded, flat over 40 minutes (no
higher peak during the load), about 0.3 vCPU idle. Disk: the install is 4.3 GB, the Wine prefix
0.55 GB, the world database 0.2 MB.

## Wine and CPUs

Distro Wine 9.0 and GE-Proton 9-27 both crash at boot with a heap corruption in `CrySystem.dll`
(`Unhandled page fault on read access to 0000000000000037`, in `RtlAllocateHeap`, right after
`CryAction.dll` loads) when Wine reports the host's 72 logical CPUs ("only 64 supported"). A
`--cpuset-cpus` limit does not help: Wine reads the topology from `/sys`. GE-Proton's Wine takes
`WINE_CPU_TOPOLOGY`; `start.sh` sets it to the container's CPU quota (at least 2, at most 16) on CPUs
the container may use, and the server boots. Override with `MISCREATED_CPU_TOPOLOGY` (`N:cpu,...`).

## Readiness and players

Ready is `CPersistentStructureManager::LoadPersistentStructures`: the level is loaded and the saved
bases are being restored, the last boot step (right after `[VoIP_Plugin] Starting VoIP Server`),
40 s to 2 minutes after launch on a warm disk. A2S is not a ready signal: the server logs on to
Steam before or after the level load depending on the boot, and when it is before, the query port
answers A2S (`Players: 0/<slots>`) while the map is still loading.

The A2S reply and the console's `status` show `players: 0/<slots>` on an empty server. The metrics
block is `strategy: none` with that ready line for now: no player count is reported until a real
join shows the A2S count go up, so that idle shutoff cannot stop a busy server. Once a join shows
`Players: 1/<slots>` in A2S, switch to `strategy: a2s` with `query_port_env: MISCREATED_QUERY_PORT`
(fallback 64092).
