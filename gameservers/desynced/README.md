# Desynced

Dedicated server for [Desynced](https://store.steampowered.com/app/1450900/Desynced/) (Stage Games).
The server is Steam app 2943070: Windows only (UE 5), installed anonymously with SteamCMD
(~110 MB) and run under distro Wine. Tested 2026-12-29 on build 27024008 (game version
`1.0.18485`), released the same minute as the client's public build 27023925; the server's
`public` and `experimental` branches carry the same manifest. The depot has no Linux server.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `DESYNCED_PORT` | `10099` | UDP game port (`-Port`) |
| `DESYNCED_QUERY_PORT` | `27015` | UDP Steam query port (`-QueryPort`): A2S and the Steam server list |
| `DESYNCED_SERVER_NAME` | `BipOps Desynced Server` | Session name (`name`), up to 64 characters |
| `DESYNCED_PASSWORD` | (empty) | Join password (`password`); empty means none |
| `DESYNCED_MAX_PLAYERS` | `8` | Player slots, 2-999 (`players`; the game's own default is 16); `0` means 8 |
| `DESYNCED_PUBLIC` | `true` | `visibility`: `public` (Steam server list) or `private` (join by address only) |
| `DESYNCED_RUN_WITHOUT_PLAYERS` | `false` | `run_without_players`: keep simulating with nobody on |
| `DESYNCED_SEED` | `0` | Map seed for a new world; `0` lets the game pick one |
| `DESYNCED_HOSTILITY` | `aggressive` | `peaceful` for a new world: `none` (0), `passive` (1), `aggressive` (2), `swarm` (3) |
| `DESYNCED_DIFFICULTY` | `1.0` | `difficulty` for a new world, 0.2-4.0 |
| `DESYNCED_RESOURCE_RICHNESS` | `1.0` | `resource_amt` for a new world, 0.5-4.0 |
| `DESYNCED_DAY_NIGHT` | `true` | `enable_day_night` for a new world |

The server takes its settings only on the command line, as JSON-like text with single quotes:
`DesyncedServer.exe <save>.desynced -Port=.. -QueryPort=.. -SessionSettings="{'name': ..}"
-GameSettings="{'seed': ..}"` (the stock `DedicatedServerLauncher.exe`, a .NET form, builds the
same line; its presets list every key). The server swaps the single quotes for double quotes and
parses JSON, so `start.sh` writes a quote as `\u0022`, an apostrophe as `\u0027` and a backslash
as `\\`, and drops control characters. Checked with the name `Bob's "Base" {1}, a\b: 'x'` and a
password with quotes, braces, a comma and a backslash: A2S and the Steam list show the name
unchanged and no other setting moved. Real double-quoted JSON fails (`Failed to parse JSON`).

Session settings apply at every start (A2S shows the new name and slot count on a saved world).
Game settings are read only when the server makes a new world; they are stored in the save
(checked by decoding it: seed 777, hostility none, difficulty 2.5, resources 3.0 and day/night off
all came back, and a restart with other values kept them). The save is `DSSG` + a zlib-deflated
MessagePack-like blob in which each value comes before its key, numbers little-endian.

Not offered: `mode` (`Separate/Versus`), `allow_faction_switch`, `behavior_limit` (the launcher
labels it "Block unlocked behaviors"), `disable_client_save` and the other terrain parameters. They
only show their effect to a game client. Workshop mods are left out.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 10099 | UDP | Game (`DESYNCED_PORT`) |
| 27015 | UDP | Steam query (`DESYNCED_QUERY_PORT`): A2S, server list |

Nothing else listens outside the container (TCP 40593 or similar is Steam's loopback IPC). Steam
advertises both numbers as they are inside the container (`gameport 10099` in
`ISteamApps/GetServersAtAddress`, `CONMETHOD:Direct`), so the outside ports must be the same
(`mirror_external`); two servers on one host need different numbers for both.

Players join from the in-game server list or with **Connect to IP** (`<address>:<game port>`).
With `DESYNCED_PUBLIC=false` the query port stops answering A2S and the server is not listed.

```sh
docker run -d --name desynced \
  -p 10099:10099/udp -p 27015:27015/udp \
  -v desynced-game:/game -v desynced-backups:/backups \
  -e BIPOPS_GAMESERVER=desynced \
  -e DESYNCED_SERVER_NAME="My Desynced Server" \
  justmiles/bipops:latest
```

## Steam client files

The install ships only `steam_api64.dll`. Without `steamclient64.dll`, `tier0_s64.dll` and
`vstdlib_s64.dll` next to `DesyncedServer.exe` the server logs no error but never binds its query
port and is not listed (direct joins still reach the game port). `start.sh` installs Valve's
anonymous Steamworks SDK redist (app 1007, Windows platform, 67 MB) into `/game/.steamworks` at
every start and copies the three files over when they differ. With them the server logs
`Server listening for Steam server list queries on port 27015` and appears in Steam's master list.

## World and saves

- The world is `/game/saves/world.desynced` (the backupdir is `/game/saves`). `start.sh` passes it
  as `Z:\game\saves\world.desynced`. If it exists the server logs `Loading save game from command
  line` and `continuing from an existing save`; otherwise it makes a new world there.
- The game writes `world.desynced.bak` (the previous save) next to it; nothing else piles up.
- An empty world is about 600 bytes: the terrain comes from the seed, and entities are only saved
  once players build. Size with a large factory was not measured.
- The server autosaves every minute (`-AutoSaveMinutes`, default 1) while players are on, logging
  `[DESYNCED] Game was auto saved to: ...`. With nobody on it did not autosave in our tests, even
  with `run_without_players` (and `-AutoSaveSeconds=20`).

## Stop

The stop is a console Ctrl+C, which the server handles as "save and shut down": it logs
`Game was auto saved to: ...` and `Shutting down server ...` and exits, about 0.25 s and 1.5 s
after the stop. The whole container stop with the stop backup took 1.4-1.7 s (four stops), and the
snapshot's `world.desynced` matched the live file (md5). A stop loses nothing.

How it works, and what each part is for:

- **A real console.** `DesyncedServer.exe` is a console program, but `wine X.exe` with stdout not
  a terminal gives it no console; SIGINT then kills it at once without a save. Started with
  `wineconsole` (and a private Xvfb, since the console window needs a display) it gets a conhost,
  prints `Press CTRL-C in this window to save the game and shut down the server`, and a SIGINT to
  its unix pid is a console Ctrl+C.
- **Output.** The console output goes to the console window only. `start.sh` copies it to stdout
  with `/usr/lib/bipops/winecon.exe tail`, which ignores the Ctrl+C itself (it is attached to the
  same console) so the save and shutdown lines still reach the log.
- **TERM ignored, not only blocked.** The container stop TERMs every process. With TERM only
  blocked, the server saved but then hung in Steam's shutdown (`src\common\pipes.cpp (902) :
  stalled cross-thread pipe.`) until `bip-stop-game` killed it 10 s later. `start.sh` starts
  `wineconsole` (and so the server, conhost and Wine's services) with TERM ignored and blocked
  and HUP ignored; the stop then takes 1.5 s.
- On a first boot in the test harness the same stall came back once the stop came within a
  minute or two of the first start: the 15 MB/s test write cap was still flushing the new 1.3 GB
  Wine prefix (1.26 GB dirty in the container's cgroup right after ready). Stopped after the flush,
  the first boot stopped in 1.4 s too. Even then the save came first and the stop took 12.4 s.

## Ready and players

The server prints nothing when it is ready. `start.sh` prints `Desynced server is ready: ...`
once the server logged `[BOOT] Running dedicated server ...` and loaded the scenario's Lua package
(`Loading mod package: Main/Freeplay`), and for a saved world `Successfully loaded save game`.
Steam registration and A2S answer at that point. A start takes about 90 s here, most of it the
two SteamCMD runs.

Players: `metrics.strategy: none`. A2S answers (`Players: 0/8`, the session name, the password
flag), but no join has been seen, so a count from it is unproven and idle shutoff stays off.

## Passwords

The server prints its session settings at boot, password included:
`[BOOT] Successfully read SessionSettings from command line: {..., "password": "..."}`. `start.sh`
masks the value in that line (`"password": "***"`) and runs the output through `mask-secrets
DESYNCED_PASSWORD`. A set password shows in A2S as `Visibility: private(password)` (the A2S
password flag), the only proof without a client that the server took it.

## Resources

Measured with nobody on, empty world: 0.42-0.51 GB of memory for the whole container and 4-17% of
one vCPU (docker stats, a 32-minute idle run: the server never exited or restarted), and the game
process alone at about 2% of a core with `run_without_players` on or off. Use with players and a
large factory was not measured (no client).

## Tests (JUST-117, on a local build)

- Five installs from an empty volume (~90 s each to the ready line at the 15 MB/s test cap),
  including the readiness gate (`verify-gameserver.sh --port 10099`: PASS).
- Five container stops: save at +0.25 s, stop done in 1.4-1.7 s, snapshot md5 = live save.
- Restart on a saved world: same world (decoded seed and settings), new session name and slots.
- Restore through the svc-metrics API (`latest.0` over a newer world with another seed): the game
  saved and stopped, the snapshot came back (md5), and the server reloaded it, in about 3 s.
