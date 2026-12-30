# Dead Matter

Dead Matter dedicated server (Steam app 2584780, anonymous SteamCMD, about 6.7 GB, Windows build
run headless under distro Wine). The game itself is Steam app 2184150 (Early Access). UE 5.2.1 with
the Steam online subsystem. Checked on 2026-12-30 on build 13806553 (project version 0.12.0.0, exe
compiled 2024-03-20; JUST-116). That is the 0.12 build that followed the client's last public build
13664354 (the 0.12 hotfix of 2024-03-07); neither has changed since. The install is the full server
(136 MB `DeadMatter/Binaries/Win64/DeadMatterServer-Win64-Shipping.exe` plus 5.9 GB of content; the
420 KB `DeadMatterServer.exe` in the root is a launcher), and there is no Linux build in the depot.

No key, login or game ownership of ours is needed. An old setup guide says a Steam client that owns
the game had to be logged in once on the machine; that is not true for this build. The install
ships no Steam client files, so on its own the server logs `Steam Dedicated Server API failed to
initialize` and runs without Steam (no query port, not listed). With Valve's anonymous Steamworks
SDK redist (app 1007: `steamclient64.dll`, `tier0_s64.dll`, `vstdlib_s64.dll`) next to the exe,
which `start.sh` installs and updates at every start, it logs
`STEAM: [AppId: 2184150] Game Server API initialized 1` and signs in as an anonymous game server.

## Run

```sh
docker run -d --name deadmatter \
  -e BIPOPS_GAMESERVER=deadmatter \
  -e DEADMATTER_SERVER_NAME="My Dead Matter" \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v deadmatter-game:/game -v deadmatter-backups:/backups \
  justmiles/bipops
```

Give it at least 24 GB of memory and 4 CPUs (see Resources).

## Ports

| Port      | Variable                | Purpose |
| --------- | ----------------------- | ------- |
| 7777/udp  | `DEADMATTER_PORT`       | Game port (`-Port=`). Players connect here. |
| 27015/udp | `DEADMATTER_QUERY_PORT` | Steam query port (`-QueryPort=`), A2S. The server list finds the server here. |

The server advertises both numbers to Steam as it sees them inside the container (A2S reports
`port 7777`, `P2PPORT 7777`), so publish both with the same number inside and outside. Two servers
on one host need different numbers for both (set both variables). The server also opens UDP 11111
on all addresses; it is not one of the documented ports, the server lists and answers without it
being published, and it is not published by the platform.

## Settings

`start.sh` rewrites `DeadMatter/Saved/Config/WindowsServer/Game.ini` from the environment at every
start (a leftover file can never add a setting):

```ini
[/Script/DeadMatter.DMGameSession]
ServerName=...
Password=...

[/Script/Engine.GameSession]
MaxPlayers=...
```

The world also keeps a copy of the session settings
(`Saved/DM/Document/48/Persistent/DM_Alberta_Persistent_WP/DMGameSession/<id>.json`, a `PropertyMap`
of Key/Value strings: `ServerName`, `Password`, `MOTD`, `Admins`, `SuperAdmins`, `BannedUsers`,
`MaxPlayerClaims`, `bVACSecure`...), loaded after Game.ini. `start.sh` sets `ServerName` and
`Password` there too (with `jq --arg`), so the values below are the ones in force on a world that
already exists.

| Variable                 | Default              | Description |
| ------------------------ | -------------------- | ----------- |
| `DEADMATTER_SERVER_NAME` | `BipOps Dead Matter` | Name in the server list: letters, digits, spaces and `- _ . ! ' ( ) [ ] # : + @ &`, up to 64 characters. Any other character becomes a space (with a warning), so a value cannot start another Game.ini line or break the command line. Also passed as `-SteamServerName=` (without it A2S shows the server's Steam ID as its name). |
| `DEADMATTER_PASSWORD`    | (empty)              | Join password: letters, digits and `- _ . ! @ * + ~`, up to 32 characters (a player sends it in the connect URL). Empty: no password. Other characters stop the start with an error rather than starting the server open. |
| `DEADMATTER_MAX_PLAYERS` | `32`                 | Player slots, 1-32. `0` means the default (the platform passes it for "the size's maximum"). |
| `DEADMATTER_PORT`        | `7777`               | Game port. |
| `DEADMATTER_QUERY_PORT`  | `27015`              | Steam query port. |

Checked on the running server by A2S (`a2s.py` in the JUST-116 notes): name `Bip Test x Password
evil` from a value with quotes and a newline followed by `Password=evil` (no extra key reached
Game.ini), `PWD_b = true` with a password and `false` without, max players 40 from `MaxPlayers=40`.
The server took 40 in A2S; 32 is its own default and the template's value, and nothing above it was
seen with players, so 32 is the cap here.

Not offered, because their effect cannot be confirmed without a game client: `MOTD`, `Admins` /
`SuperAdmins` (nobody is an admin; both are empty in a new world), `bIsHardcore` and vehicle
options. Mods are left out.

## Joining

Players find the server in the in-game server list (Steam master list, game ID 2184150; A2S answers
with the name, map `DM_Alberta_Persistent_WP`, version `0.8.0.1` and `CONMETHOD = Direct`). The
password, when set, is asked for at join. A real join has not been tested (no game client).

The log masks a joining player's password (`LogNet: Login request: ...?Password=...` becomes
`?Password=***`) and the password value anywhere else.

## Saves, stop and backups

The world is `DeadMatter/Saved/DM/Document/48/`: about 34,000 small JSON documents (~280 MB) in a
fresh world, one per object (`Persistent/DM_Alberta_Persistent_WP/<class>/<id>.json` for doors,
containers, vehicles, the game session; `Runtime/...` for items spawned at run time). Each is
written when its object changes; a fresh world writes most of them in the first minutes, and loot
containers keep rewriting theirs as loot refreshes. A start loads them back (`LogDocumentSubsystem:
Display: Loaded file ...`, filtered from the log). Nothing piles up: the documents are rewritten in
place. The backup is the whole `Saved/DM` folder.

Stop: the server has no save on exit. A console Ctrl+C (`kill -INT` on the game) ends it at once
with no shutdown or save lines; SIGTERM ends Wine at once. Nothing needs a save on exit, since each
object was written when it changed, so the stop hook kills Wine at once. Measured with
`docker stop -t 30`: the game was gone after 2.1 s, the stop backup of `Saved/DM` took 4.5 s, the
whole stop 6.6 s. Player characters could not be checked without a client (a character may only be
written at logout): the catalog readme asks players to log out before a stop.

Logs: UE moves the last log aside as `DeadMatter-backup-<time>.log` (~30 MB per boot); `start.sh`
keeps three, and three `Saved/Config/CrashReportClient/UECC-*` folders.

## Readiness and players

A boot takes 10-16 minutes: the server loads the whole map (`UWorldPartitionStreamingPolicy:
CellsToActivate(5234)`) before it ticks. It logs `[ADMGameSession::RegisterServer: 27] Starting
server registration...` three times: twice at log frame 0 while the map loads, then once more when
the world is loaded and the server ticks at 30 Hz.

Steam: the game signs in to Steam only once the map is loaded, and UE waits 15 s for the session
(`FOnlineAsyncTaskSteamCreateServer`). On the boots that worked the sign-in took ~2 s and A2S
answered right after. On a first boot of a new world under the test's 15 MB/s write cap the server
was still writing its new world (ticks 7 s apart), the sign-in (`Binaries/Win64/logs/
connection_log_7777.txt`: every CM ping timed out) took 15 s, and the session failed:
`Async task 'FOnlineAsyncTaskSteamCreateServer bWasSuccessful: 0' failed in 15.01 seconds`. The
game's own retries (every ~95 s) then fail the same way and A2S never answers, so the server is
never listed. `start.sh` watches for that line and relaunches the game (at most twice); a relaunch
boots the saved world.

Ready: `start.sh` prints `Dead Matter is ready: listed on Steam as '<name>' (A2S answers on query
port <port>)` once the late `RegisterServer` line (non-zero frame number) is in the log and the
server answers an A2S_INFO query (a perl UDP probe with the challenge round trip). That is the
`ready.log_pattern`. `ready.timeout: 40m` keeps svc-metrics from reporting ready at its default
10 minutes (a boot plus one relaunch).

Players: `strategy: none` until a real join has been seen. The server answers A2S with a players
field, but no join has been logged on this build, so the count is not proven and idle shutoff stays
off. Candidate: `strategy: a2s`, `query_port_env: DEADMATTER_QUERY_PORT`, `port: 27015`.

## Resources

Measured idle (nobody on) on a 36-core host: 13 GB while the map loads, then 19.1 GiB resident
(steady for 90+ minutes) and about 3 cores (290-310% CPU, sampled every minute for 14 minutes; the
AI director and loot keep running with nobody on). One empty server ran 1 h 33 min without
exiting. Use with players was not measured. Disk: the install is 6.7 GB, the Wine prefix ~1.3 GB,
the world ~0.3 GB, logs ~0.1 GB.

| Step                                   | Time |
| -------------------------------------- | ---- |
| Install from an empty volume (6.7 GB)  | about 8 minutes at a 15 MB/s write cap |
| Boot to ready                          | 10-16 minutes (first boot of a new world the longest) |
| Stop (with the stop backup)            | 2-7 s (four stops) |
| Restore (`POST /api/backups/latest.0/restore`) | ~6 s, then a 10-15 minute boot |
