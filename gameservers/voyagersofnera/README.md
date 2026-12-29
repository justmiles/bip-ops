# Voyagers of Nera

Voyagers of Nera dedicated server (Steam app 3937860, anonymous SteamCMD, about 8 GB, Windows
build run under distro Wine). The game itself is Steam app 2686630. UE5; the server lists itself
through Epic Online Services (Redpoint EOS), not Steam. Checked on 2026-12-29 on build 27490480
(game data 0.16.16.52366, released the same day as client build 27490424; JUST-107). The depot
holds only the Windows server (no hidden Linux build), and no product key, Steam login or EOS
credential of ours is needed: the server logs in to EOS as a dedicated server by itself.

## Run

```sh
docker run -d --name voyagersofnera \
  -e BIPOPS_GAMESERVER=voyagersofnera \
  -e NERA_SERVER_NAME="My-Nera-Server" \
  -p 7777:7777/udp -p 7778:7778/udp \
  -v nera-game:/game -v nera-backups:/backups \
  justmiles/bipops
```

## Ports

| Port     | Variable    | Purpose |
| -------- | ----------- | ------- |
| 7777/udp | `NERA_PORT` | Game port (`-Port=`) |
| 7778/udp | (derived)   | Beacon port, always the game port + 1 |

Measured: with `-Port=17777` the server binds UDP 17777 and 17778 and nothing else (no query port,
no RCON, no TCP listener). The EOS session advertises the public address EOS sees and the
server's own port numbers, so publish both ports with the same number outside and inside. Two
servers on one host need game ports at least 2 apart. The Steam game server API is not used
("Steam Dedicated Server API failed to initialize" is harmless).

## Settings

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `NERA_SERVER_NAME` | `BipOps-Nera` | Server list name (`HostServerDisplayName`). Letters, digits, spaces, `-` and `_`, up to 50; other characters become spaces (a warning says so). The default has no spaces, since hosting guides report list trouble with spaces and symbols |
| `NERA_PASSWORD` | (none) | Join password (`HostServerPassword`); letters, digits, `-`, `_`. Any other character stops the start with an error, so the server never runs open by mistake. Not yet checked from a client |
| `NERA_MAX_PLAYERS` | `10` | Player slots (`MaxPlayers`), 1-10; `0` means 10 |
| `NERA_AUTOSAVE_SECONDS` | `60` | Autosave interval (`AutosaveTimerSeconds`), 10-900 (the game's default is 300) |

`start.sh` writes `BoatGame/Saved/PersistedData/CustomConfig/CustomHostServerUserSettings.ini`
(section `[/Script/BoatGame.BGCustomHostServerSettings]`, CRLF, mode 600) at every start. The
server reads it and does not rewrite it. The game rules file next to it,
`CustomGameUserSettings.ini` (`DifficultyPreset`, `GatheringRateMultiplier`, damage multipliers,
`Disable...` switches), is left as the server creates it: no rule can be read back without a
game client, so none is offered.

What was checked on a running server: `AutosaveTimerSeconds` (saves every 30 s with 30, every
60 s with 60, the first after 300 s with the stock file). The name, password and slots go only
into the EOS session and to clients; the server never logs them (not even with VeryVerbose
`LogOnline`/`LogRedpointEOS`), so they still need a real client to confirm. The password never
appears in the log; `start.sh` masks it anyway.

## Joining and the invite code

Players join from the in-game server list, by direct connect (`IP:port`), or with the invite code.
The server logs `LogBGSession: HOSTING INVITE CODE: XXXXXXX` and writes the same code to
`BoatGame/Saved/DedicatedServerMagicJoinCode.txt`. **The code changes at every start.** The binary's
join check ("You must provide the password or invite code to join this server.",
`EBGServerAuthenticationMethod::MagicJoinCode`) treats the code as an alternative to the password,
so with `NERA_PASSWORD` set `start.sh` replaces the code in its output with
"(hidden: the server has a password; join by name or address)". Without a password the code stays
in the log: it is the quickest way in.

## Saving and stopping

The world lives in `BoatGame/Saved/PersistedData/<server id>/`: two slots, `Blue/` and `Green/`
(`Server/Server.txt`, JSON), written alternately, and `SaveManifest.json`, written after the slot
and naming the last good one. An autosave of an empty world takes about 20 ms. The save holds the
server id and `ServerElapsedTimespan`, which keeps counting across restarts (how a reload was
checked).

**A stop does not save.** Neither a console Ctrl+C (with a display) nor a plain SIGINT (headless,
which kills the server at once) writes the world: the save files keep their autosave mtime. The
shipping build has no save command or RCON, and its persistence code has no save-on-exit path. So a stop
or a crash loses the play since the last autosave, and `NERA_AUTOSAVE_SECONDS` defaults to 60.
The stop still sends a console Ctrl+C: the server then logs
`Engine exit requested (reason: ConsoleCtrl RequestExit)`, closes the
EOS session (it leaves the list at once) and its log (`Log file closed`) about 4 s later, and a
stop never cuts a save in half. Wine delivers SIGINT as Ctrl+C only when the server has a console,
which Wine creates only with a display, so `start.sh` runs a private TERM-blocked Xvfb; headless,
the same SIGINT killed the server on the spot. The Wine process lingers 30+ s after the log
closes, so the stop hook moves on at `Log file closed` and kills what is left. Measured under s6:
the game exited 5.4 s after the stop request, the stop backup took 0.3 s, and the snapshot's save
files matched the live ones (md5).

## Readiness and players

Ready line: `LogCommonSession: OnStartSessionComplete(SessionName: GameSession, bWasSuccessful: 1)`,
about 20 s after launch on a warm disk (the first launch after an install takes about 1.5 minutes).
The invite code line comes just before it.

There is no query port, A2S or RCON, and no join has been seen on this build, so the metrics
strategy is `none` (ready-only mode: the boot phase is reported, `server_ready` is not, and idle
shutoff stays off). The binary has the usual Unreal join lines (`Login request: ...`,
`Join succeeded: ...`); switch to `logregex` once a real join log shows them and a leave line.

## Resources

Idle, nobody on (34 minutes sampled once a minute on a fresh install, no exit): 1.6 GB of memory
and 0.06-0.34 vCPU (mostly about 0.14). Disk: 8 GB install, 1.3 GB Wine prefix, an empty world's
save under 1 MB. Hosting guides ask for 6-8 GB of memory with players; use with players was not
measured.

## Backup and restore

Checked through the svc-metrics API: a backup (`POST /api/backups`) takes about 0.2 s. With both save
slots and the manifest overwritten by junk, a restore of `latest.0` took 6.3 s (stop, safety copy,
copy back, relaunch); the files matched the snapshot (md5), the game relaunched on its own and was
ready 17 s later, and its next autosave carried on from the restored world (same server id, elapsed
time 2117.6 s + 60 s).

## Log noise

Two lines repeat forever on an idle server and are dropped from the output:
`LogCommonSession: Error: SearchingPlayer is invalid` (every 30 s) and the game clock's
`UBGGameClockComponent::OnPerRealSecond Day/Night` ticks. The full log stays in
`BoatGame/Saved/Logs/BoatGame.log` (the last five runs are kept as `BoatGame-backup-*.log`).

## Test record (JUST-107, build 27490480)

- Three installs from an empty volume at the 15 MB/s test write cap, each ready in about 12
  minutes (download ~2 min, flush, then a cold first launch of ~1.5 min); one on a local build,
  two on `justmiles/bipops:sha-7c5bc7d` (one through `scripts/verify-gameserver.sh --port 7777`).
- A stop and a second start on the same volume: same world (server id, elapsed time carried on),
  byte-identical settings files, a new invite code. Stops under s6 took 5.0-5.8 s in total.
- An empty server ran 34 minutes without exiting (33 autosaves).
- A backup and a restore over a corrupted world brought it back (see Backup and restore).
