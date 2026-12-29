# TerraTech Worlds

Dedicated server for [TerraTech Worlds](https://store.steampowered.com/app/2313330/TerraTech_Worlds/)
(Payload Studios). The server is Steam app 2533070: Windows only (UE 5.4), installed anonymously
with SteamCMD (~6 GB) and run under distro Wine. Tested 2026-12-29 on build 23014252
(ProjectVersion `0.8-unstable.3`, built 2026-04-29, the same hour as the client build 23014016;
the `public` and `ttw_unstable` branches carry the same build). The depot has no Linux server.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `TTW_PORT` | `7777` | UDP game port (`Port` in the settings file) |
| `TTW_MAX_PLAYERS` | `8` | Player slots, 1-8 (`SlotCount`); `0` means 8 |
| `TTW_MAP` | `Niburu` | Planet for a new world: `Niburu` (map `Alpha_04`) or `Phaeton` (procedural map `ProGen`) |

`start.sh` edits `/game/dedicated_server_config.json` in place at every start (a Steam validate
puts the stock file back). It also fixes `Slot` to `bipops` (so every start resumes the same
world), `Password` to empty, `MaxBackupCount` to 2 and `BackupInterval` to 3600. The planet rules
(`PlanetSettings`, `ReplacePlanetSettings`) keep the values the install ships;
`dedicated_server_attributes.txt` in the install root documents every key.

Not offered: the join password and the planet rules. The server reads them, but nothing on the
server shows their effect without a game client (no log line, query or console). `Port` (the bind
line) and `Map` (the `Browse:` line) are proven in the log.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 7777 | UDP | Game (`TTW_PORT`) |

Nothing else is bound: no Steam query port, no A2S, no RCON. The server's EOS login fails without
credentials (`EOS: Unable to Login() user (0) due to missing auth parameters`, harmless), so it is
not listed anywhere: players choose **Join Dedicated Server** and type the address and port.
Because nothing is advertised, the outside port can differ from the inside one, and two servers on
one host only need different outside ports.

```sh
docker run -d --name ttw \
  -p 7777:7777/udp \
  -v ttw-game:/game -v ttw-backups:/backups \
  -e BIPOPS_GAMESERVER=terratechworlds \
  -e TTW_MAP=Niburu \
  justmiles/bipops:latest
```

## World and saves

- The world is `TT2/Saved/WorldSaves/AutoSave_Server_bipops_*.tera` (the backupdir is `TT2/Saved`,
  without `Logs/`, `Crashes/` and `Config/`). At start the server lists `WorldSaves` and loads the
  newest valid file of the slot; an unreadable one logs `LogSaveLoad: Error: Invalid world save:
  ...` and the server starts a new world instead. The game's own backups (`.bak_N`, at most one per
  `BackupInterval`) sit next to it, capped at 2.
- **An empty server never saves.** Its autosave stays paused with nobody on (with `[Core.Log]
  LogSaveLoad=VeryVerbose` in `Saved/Config/WindowsServer/Engine.ini` it logs `Auto-save is paused`
  every frame), so no world file exists until a player has played, and until then every start makes
  a new planet (a new `planetGuid` in the `Browse:` line). A stop, reload and backup of a real world
  could not be shown without a client.
- Stop: a console Ctrl+C (the server gets a private Xvfb so that Wine gives it a console; headless,
  the same SIGINT kills it). The server tears the world down and logs `Log file closed` within
  about 2 s; the whole container stop, stop backup included, took about 4.5 s. The binary has an
  `Auto-saving on game exit` path, but with no world to save it could not be proven: a stop may lose
  the play since the last autosave.
- The `tt.autosave.*` console variables exist (`enable`, `time`), but this shipping build has no
  `-ExecCmds` and no console input, and a `[SystemSettings]` value could not be checked on a paused
  autosave, so the interval is left at the game's default.

## Readiness and players

The game logs no ready line at normal verbosity (`Waiting Players...` from older guides is not in
this build). The world is up at `Bringing up level for play`, then the planet's streaming levels
activate (`LogLevel: ActivateLevel ...`) and the game loop starts about 5 s after the last one.
`start.sh` prints `TerraTech Worlds server is ready: ...` once the world is up and no level has
activated for 10 s (about 15 s after launch on a warm disk). That line is the `ready.log_pattern`.

Players: `strategy: none` (svc-metrics ready-only mode, no `server_ready`, so idle shutoff stays
off). There is no query port, and the join/leave lines (`Login request`, `Join succeeded`,
`ATTGameMode::Logout Player name=...`) have not been seen from a real client yet.

## Resource use

Idle, nobody on: the server process uses about 2.1-2.2 GB; the whole container (Wine helpers and
Xvfb included) 2.4 GB, steady over 36 minutes, at 0.12-0.25 vCPU on Niburu and about 0.3 vCPU on
Phaeton. Use with players was not measured (no client). Disk: the install (~6 GB) plus the Wine
prefix (~1.3 GB).

## Test results (JUST-113, build 23014252)

- Clean first install from an empty volume, 3 of 3 at the 15 MB/s test write cap: ready after
  608, 658 and 538 s (download and flush ~8-10 minutes, then ~25 s to ready).
- On the first boot after an install the game loop stalled once for 44 s shortly after the ready
  line (`UNetDriver::TickDispatch: Very long time between ticks ... Realtime: 44.47`) while the
  capped disk was still flushing the install (log lines reached the file 28 s late). Warm starts
  and relaunches showed no stall. Unreal queues join packets during a stall (client connect
  timeout 60 s), so a join in that window is slow, not refused.
- An empty server ran 36 minutes after ready without exiting (phase `ready` throughout).
- Stop (`docker stop -t 30`, `S6_KILL_GRACETIME=10000`): game exited 2.7-3.5 s after the stop
  request, whole stop with the stop backup 2.9-4.4 s, exit 0 (4 stops, Niburu and Phaeton).
- Backup and restore through the svc-metrics API with a fixture file in `WorldSaves`: the
  snapshot held it (same md5), a restore after corrupting it brought the md5 back in 7 s, and the
  game relaunched (ready 27 s after the restore started) and tried to load exactly that file.
- Settings: `TTW_PORT=7790` bound 7790 only, `TTW_MAP=phaeton` loaded `ProGen`, `TTW_MAX_PLAYERS=4`
  wrote `SlotCount: 4` (slots cannot be read back without a client).

## Notes

- `TT2Server.exe` in the root is only a launcher; `start.sh` runs
  `TT2/Binaries/Win64/TT2Server-Win64-Shipping.exe -log -nullrhi` directly (Steam's launch arguments).
- The shipping build writes nothing to stdout; `start.sh` follows `TT2/Saved/Logs/TT2.log` and
  drops the ~70 `Registering network metrics listener` lines of each boot. No password ever reaches
  the log (tested with one set in the settings file).
- `[Core.Log] global=Verbose` in `Engine.ini` crashed the server at boot (access violation); per-category
  verbosity works.
- Mods are not supported.
