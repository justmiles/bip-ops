# Swords 'n Magic and Stuff

Swords 'n Magic and Stuff dedicated server (Steam app 2058450, anonymous SteamCMD, about 1.5 GB,
Windows build run headless under distro Wine). The game itself is Steam app 810040, by Kindred
Games. UE 4.26 with the Steam online subsystem. Checked on 2026-12-29 on build 22822160 (server
version 1.10.2.1, JUST-112): the install is the full server (83 MB
`SNM2020/Binaries/Win64/SNMASServer-Win64-Shipping.exe` plus a 1.3 GB pak; the 450 KB
`SNMASServer.exe` in the root is a launcher). Build 22822160 went public on 2026-04-16, the same day
as the client's current public build 22811219. There is no Linux build in the depot, and no key or
login of ours is needed: the server logs on to Steam as an anonymous game server. It runs on Wine's
own C++ runtime (no Visual C++ redistributable is installed).

The install ships the vendor's notes in `SNM2020/Content/Docs/` (`Dedicated-Server-README.txt`,
`Dedicated-Server-Game.ini`, `Dedicated-Server-Engine.ini`, `Dedicated-Server-CustomPorts.txt`);
read them first.

## Run

```sh
docker run -d --name swordsnmagic \
  -e BIPOPS_GAMESERVER=swordsnmagic \
  -e SNM_NAME="Goblin Sword Tavern" \
  -e SNM_OWNER_STEAM_ID=7656119xxxxxxxxxx \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v swordsnmagic-game:/game -v swordsnmagic-backups:/backups \
  justmiles/bipops
```

## Ports

| Port      | Variable         | Purpose |
| --------- | ---------------- | ------- |
| 7777/udp  | `SNM_PORT`       | Game port (`-Port=`) |
| 27015/udp | `SNM_QUERY_PORT` | Steam query port (`-QueryPort=`), answers A2S |

Both numbers are taken from the command line (`-Port=7778 -QueryPort=27016` bound 7778 and 27016,
and A2S advertised game port 7778). The server registers with the Steam master list with the numbers
it sees inside the container (`CONMETHOD=Direct`), so publish both with the same number outside and
inside. Each container has its own network, so two servers on one host only need different numbers.

## Settings

The game reads its settings from environment variables, which win over
`SNM2020/Saved/Config/WindowsServer/Game.ini` (checked: an env name beat the file's
`DedSrv_Name`, and the file's `DedSrv_MaxPlayers` applied when the env var was absent). `start.sh`
checks each value, exports the checked value under the game's own variable name, and removes
`Game.ini` at every start, so an old file can never add a setting. Values are passed in the
environment (no file is written), so a value cannot change another setting.

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `SNM_NAME` | (per server) | Server list name: 2 to 5 different words from the game's word list (see below). Empty or refused: this server's default name |
| `SNM_OWNER_STEAM_ID` | (none) | SteamID64 of the owner (17 digits, `7656119...`), who gets the admin panel in the pause menu and can add moderators. Anything else, or empty, passes `0`: nobody is owner |
| `SNM_PASSWORD` | (none) | Join password. Control characters are dropped, cut at 64 characters. **Not secret:** the game publishes it in its A2S rules |
| `SNM_MAX_PLAYERS` | `16` | Player slots, 1-16; `0` means 16 |
| `SNM_RESET_TIME_OF_DAY` | `00:00` | Time of the daily world reset, `HH:MM`, container time (UTC) |
| `SNM_DAYS_UNTIL_RESET` | `1` | Days between resets, 1-365. The vendor "HIGHLY" recommends 1 ("you may run into strange errors if the server runs for longer than a day"); not offered in the catalog |
| `SNM_RESET_WARNINGS_IN_MINUTES` | `60,30,5,1` | Warnings before a reset, minutes, comma separated (sorted descending as the game needs); not offered in the catalog |

What was checked on the running server: the server prints its whole session configuration at every
start (`Creating Steam session with configuration:` with name, password, owner, slots, days until
reset and warnings), and A2S shows the same values: `ServerName_s`, `OwnerID_s`, `Password_s` (rules),
max players (info), plus `PlayerCount_i` and the stable `ServerId_s`. The password flag in A2S_INFO
stays 0 with a password set.

### Server name

The vendor: "You must pick between 2 and 5 UNIQUE words ... The words are case insensitive". The list
is written to `SNM2020/Saved/Logs/Allowed-Words.txt` at every start and "changes from time to time".
Results on build 22822160:

| Name | Result |
| ---- | ------ |
| `goblin tavern` | taken as `Goblin Tavern` (case fixed) |
| `Goblin  Sword` | taken as `Goblin Sword` |
| `Goblin 'n Sword` | taken (`'n` is on the list) |
| `Goblin` | refused: "Server name shorter than 2 words" |
| `Goblin Sword Axe Bow Tome Gem` | refused: "Server name longer than 5 words" |
| `Goblin Goblin` | refused: "The word "Goblin" is has been specified more than once" |
| `Goblin, Sword` | refused: "The word "Goblin," is not allowed" |
| `Sleepy Haven`, `The Eyre Sword` | refused: the name is split at spaces, so the list's two-word places never pass |

A refused name logs `Invalid server name "...". Reason: ...` and `Stopping dedicated server`, and the
process exits (an invalid owner the same way, and Steam's file writer can keep it alive a while).
`start.sh` checks the name against the list from the last start (a built-in copy of the build
22822160 list before the first start) and falls back to the server's default name with a warning
saying why. If an update drops a word anyway, the game refuses the name and `start.sh` restarts once
with the default name. The default name is three random words (a creature, a thing and a place)
picked at the first start and kept in `/game/.bipops/swordsnmagic-default-name`; with no name the game
would pick a new random name at every start. Two servers may share a name: both got a Steam session
at the same time.

### Owner

Without any owner the server refuses to start ("Invalid DedSrv_OwnerSteamID; you must specify a valid
Steam user's ID to set the owner of this server. Stopping server."), but it takes any non-empty text
(`12345`, `0` and `none` all started). `start.sh` passes only a real SteamID64 and `0` otherwise, which
no Steam account has, so nobody is the owner by default.

### Players

The vendor: "Kindred Games has only tested up to 16 players at this time. Anything more than that is
currently unsupported." The server has no cap of its own (300 was applied; A2S's one-byte field then
said 44), so `start.sh` caps it at 16.

## Joining

The Steam session (`LogSnMDedicatedServer: Succeeded to create Steam session with ID: ...`, the ready
line, about 15 s after the launch) puts the server in the Steam master list; players open
**Multiplayer** in the game and pick it from the server list. The vendor notes only describe the list
("It may take a few minutes for your server to show up"); joining by address was not checked (no
client).

## Saves, stop and backups

The world is `SNM2020/Saved/SaveGames/Global_A.Data` and `Global_B.Data` (UE save games through the
Rama save system, ~240 KB: streaming level states, the event calendar, quest and corruption actors),
written in turn about every 60 s, also on an empty server, and once right after the boot.
`ServerSettings.sav` holds the server's `ServerId` (A2S `ServerId_s`), `Preferences.sav` server
preferences. No player data was found in the server's save; where characters are kept could not be
checked without a client. Nothing piles up in `SaveGames`; `start.sh` keeps five old logs of each kind
and three `CrashReportClient` folders.

**No save on stop.** SIGTERM ends Wine at once; a console Ctrl+C (with a private Xvfb, so Wine gives
the server a console) closes the log within ~1.5 s but writes no save, and headless it does nothing.
The stop hook waits until the newest save file has not changed for a second (at most 3 s), then ends
the server: a stop loses at most the last minute. Measured under `/init` with the platform's env: the
game was gone 0.85 s after the stop request and the stop backup took 0.2 s; the backup's
`Global_*.Data` and `ServerSettings.sav` matched the live files (md5). A second start on the same
volume loaded the same world: same `ServerId`, and the save's event calendar kept its order (a fresh
world gets a different order).

A backup, a wipe of `Global_*.Data` and `ServerSettings.sav`, and a restore of `latest.0` (through the
svc-metrics API) brought back the files (md5), the `ServerId` and the calendar, and the game relaunched.

## Reset

The server reloads its world every `SNM_DAYS_UNTIL_RESET` days at `SNM_RESET_TIME_OF_DAY` (container
time, UTC), **inside the running process**: the container does not restart and nothing exits.
Measured on 2026-12-30 00:00 UTC on an empty server started at 20:28 (JUST-112):

```
23:00:19 Server is resetting in 60minutes.        (also 30, 5 and 1 minutes before)
00:00:29 Server reset starting; updating Steam with details.
00:00:29 Alerted players of reset; resetting in 5 seconds.
00:00:34 Resetting server.
00:00:47 Setting reset timer for 86,353 seconds
00:00:47 World loaded; updating Steam.
00:00:47 Steam updated with server running; players should be able to join.
```

The same process (same pid) kept running, A2S answered with the same name and `ServerId_s`, and the
autosave carried on. The world save after the reset held exactly the same entries as the save just
before it (the `strings` of `Global_A.Data` sorted are identical; only the order of the saved actors
changed), event calendar included: on an empty world the reset reloads the save, it does not wipe it.
What a reset does to changes players made (house plots, community chests, processors) could not be
seen without a client. There is no new `Succeeded to create Steam session` line after a reset, so the
ready signal is not repeated (svc-metrics stays `ready`).

The first reset comes at the next reset time at least 3 hours away: a start less than 3 hours before
it defers the first reset by 24 hours (vendor, and the boot log `Setting reset timer for N seconds`;
a start at 20:28 for 00:00 gave 12,730 s), so a test of the reset needs a 3+ hour run.

## Metrics

`strategy: none` with the ready line above, until a real client has joined. A2S answers on the query
port with a players field and a `PlayerCount_i` rule (both 0 with nobody on), but no join has been seen,
so idle shutoff stays off. Once a join log exists: `strategy: a2s`, `query_port_env: SNM_QUERY_PORT`,
`port: 27015`.

## Resources

Idle with nobody on: about 1.75 GB resident (`VmRSS` 1.75 GB, flat over 30+ minutes) and about 0.2 of
one CPU. A first install from an empty volume at the 15 MB/s test write cap takes 4-5 minutes to the
ready line (3 of 3); the Wine prefix adds 1.2 GB to `/game`.
