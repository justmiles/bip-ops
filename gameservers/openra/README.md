# OpenRA

Dedicated server for [OpenRA](https://www.openra.net/), the free and open source remake of the
classic Command & Conquer strategy games: **Red Alert** (`ra`), **Tiberian Dawn** (`cnc`) and
**Dune 2000** (`d2k`). It runs the official release's own dedicated server (`OpenRA.Server`,
native Linux x86_64, headless, self-contained .NET 6), which hosts a lobby and relays the players'
orders; the game itself runs in the players' clients. OpenRA is not on Steam: `install.sh`
downloads the selected game's AppImage from the project's GitHub releases, so no game files are
part of the image. Tested 2026-12-31 on `release-20250330` (the newest stable release).

No account is needed to download, to run the server, or to join it: players get the free game from
https://www.openra.net/download/ and join by address.

## Licences

The engine and the mods are GPL-3 (`COPYING`); the bundled libraries are MIT, zlib, LGPL and
FreeType licensed (`AUTHORS`). The GeoIP database is IP2Location LITE (CC BY-SA 4.0, credited in
`AUTHORS`). Checked in all three AppImages of `release-20250330` (the client players run is the
same AppImage):

| Files | Found | What the server holds |
|-------|-------|-----------------------|
| Code, rules, Lua, translations (`*.dll`, `*.yaml`, `*.lua`, `*.ftl`) | GPL-3 (OpenRA repo) | kept |
| Lobby maps made for OpenRA (RA 82, TD 80, D2K 16) | in OpenRA's GPL repo, made by OpenRA contributors | kept |
| Campaign missions and the menu map | not playable on a dedicated server | left out |
| Maps by "Westwood Studios" (all missions, 27 D2K lobby maps, 1 RA lobby map) | conversions of EA's original maps; no licence of their own | left out |
| `mods/ra/ZoodRangmah.ttf` | "Copyright (c) 2007 by Zood Sansern Rianthong. All rights reserved." no licence | left out (client only) |
| `mods/d2k/Dune2k.ttf` | based on Albertus ("Copyright (c) 1992-95 ElseWare") | left out (client only) |
| Sounds (`*.aud`, `*.wav`), sprites, palettes, tiles in `mods/*/bits` and map folders | some from Westwood/EA games ("dino voices ... from Sole Survivor", D2K announcer lines) | left out (client only) |
| `global mix database.dat` | file name list for EA's archives | left out |

`install.sh` keeps only what the server reads (see its header). OpenRA's own lint
(`OpenRA.Utility <mod> --check-yaml`) prints the same result for this set as for the full
AppImage, and the server computes the same map hashes (a map's hash covers only `map.yaml`,
`map.bin`, `map.png` and Lua), so players' clients see the maps as the same maps.

**EA's game files.** OpenRA plays with the original games' art and sound, which belong to EA. The
server neither holds nor needs them: it runs with no `Content` folder. Each player's client offers
to fetch them after install: Tiberian Dawn and Red Alert from the freeware releases EA made of
C&C Gold (2007) and Red Alert (2008), mirrored by the OpenRA project, or from the player's own
disc or C&C Remastered Collection on Steam; Dune 2000 from OpenRA's mirrors or the player's own
original disc. EA's freeware releases allow free personal use and do not cover selling the files;
the files never pass through BipOps.

Player-made maps from the OpenRA Resource Center have their own terms: the server never downloads
them (`QueryMapRepository` off), so only the lobby maps above can be picked.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `OPENRA_PORT` | `1234` | Game port, TCP (`Server.ListenPort`) |
| `OPENRA_GAME` | `ra` | `ra` (Red Alert), `cnc` (Tiberian Dawn) or `d2k` (Dune 2000). Each game is installed on first use; its replays live in their own folder |
| `OPENRA_SERVER_NAME` | `BipOps OpenRA Server` | `Server.Name`. The server removes `# @ : [ ] { } < > " \`` and tabs |
| `OPENRA_PASSWORD` | (empty) | `Server.Password`. Empty: anyone with the address can join |
| `OPENRA_MOTD` | `Welcome, have fun and good luck!` | Message of the day, shown in the lobby chat on join (one line, up to 500 characters) |
| `OPENRA_MAP` | (empty) | Start map: a lobby map's title (`Behind the Veil`) or file name (`behind-the-veil`), any case. Empty or unknown: the server picks one. The lobby admin can change it |
| `OPENRA_ENABLE_SINGLEPLAYER` | `true` | `Server.EnableSingleplayer`: one player can start a match alone (against bots). `false` needs two humans |
| `OPENRA_ENABLE_VOTE_KICK` | `true` | `Server.EnableVoteKick`: players can vote to kick a player |
| `OPENRA_RECORD_REPLAYS` | `false` | `Server.RecordReplays`: a replay of every match in `Replays/` |
| `OPENRA_REPLAY_LIMIT_MB` | `200` | Disk space for replays; the oldest are deleted past it (checked every 30 s) |

All settings go into the server's own `settings.yaml` in its support dir, written at every start
(mode 600); only the game and the support dir are on the command line, so the password is not in
the process list or the log. Values have control characters removed (no value can add a setting
or a line) and `#` escaped (MiniYaml comment); leading and trailing spaces are dropped.

Fixed, not offered: `AdvertiseOnline` off (the master server would get the inside port: players
join by address), `QueryMapRepository` off, `DiscoverNatDevices` off, `RequireAuthentication` off
and no profile lists (they need OpenRA forum accounts), `ShareAnonymizedIPs` off (players do not
see each other's partial addresses), `EnableGeoIP` on (the database is in the install, no outside
call: players see each other's country flag), `EnableLintChecks` on, `Debug.CheckVersion` and
`Debug.SendSystemInformation` off. The server makes no outside connections (checked in
`/proc/<pid>/net` during matches).

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| `OPENRA_PORT` (1234) | TCP | Game (lobby and match). Any outside port works (tested 41234 -> 1234) |
| 35891 | UDP | LAN query, inside the container only (ready and player count); do not publish |

## Data

`backupdir` is `/game/openra-data`, one support dir per game (`ra`, `cnc`, `d2k`):
`Replays/<game>/<release>/*.orarep`, `motd.txt` and `Logs/` (the current run's logs, rewritten at
each launch). `settings.yaml` holds the password and is rewritten at every start, so it is left
out of the backups. The install lives in `/game/openra/<game>` (~100 MB each).

**What a stop loses:** OpenRA keeps no world. A match exists only in the server's memory and the
players' games, so a stop (or a restore) ends a match in progress; a replay being recorded is cut.
Lobby settings changed by the admin (map, options) last until the next start. The stop itself
takes well under a second (`game exited after 231-329 ms`, stop backup ~200 ms).

## Admin, players and versions

- The first player to join is the lobby admin; when the admin leaves the lobby the next player
  becomes admin. The admin picks the map and the game options (starting cash, tech level, game
  speed, crates, fog, ...), adds and removes bots, opens and closes slots, moves players to
  spectators, kicks players (with a temporary ban), passes admin on, and starts the match.
- Players join only in the lobby: the server turns away new players while a match runs. When
  the last player leaves a match the server opens a new lobby (same process). If the server
  process exits on its own (a crash: a lobby admin's client that starts a match before it loaded
  the map crashes `release-20250330`), `start.sh` starts it again within 5 s; it gives up after 5
  exits in 10 minutes.
- Slots: the map sets them (2-12 in RA and D2K, 2-16 in TD); any number of spectators can join.
- Version: the client must be exactly `release-20250330` (same game); another version gets
  "Server is running an incompatible version." Playtest builds cannot join.

## Ready and player count

`start.sh` asks the server for its game record over OpenRA's own LAN query (`openra-info.py`,
UDP 35891 inside the container) and prints `[bipops] OpenRA server ready` once it answers (the
lobby is open), then `[bipops] Players online: N` every 30 s on a change and every 10 minutes.
N is the server's own count of humans in a slot plus spectators; bots are counted apart and
not included. Checked with a test client built on the release's `OpenRA.Game.dll`: 1 player,
2 players + 1 spectator (lobby and match), 6 and 12 clients, a bot not counted, and 0 after the
match when the last player left.

## Resource use (release-20250330, measured)

| State | CPU | Memory |
|-------|-----|--------|
| Empty lobby | ~0.5% of one core | ~175-200 MiB (server RSS ~198 MB) |
| Match, 6 clients | ~11% | ~200 MiB, ~80 kbps out per client |
| Match, 12 clients (8 players + 4 spectators) | ~15% | ~190 MiB, ~160 kbps out per client |

## Tested (2026-12-31, JUST-135)

On the image built from this commit (and the gate and restore again on `sha-577f43a`):

- Clean installs from an empty volume, three in a row (ra, cnc, d2k) plus three earlier ra installs:
  ready in 57-79 s at the 15 MB/s test write cap (~45-55 MB download each).
- All three games started a match and took a player; two servers on one host (each on 1234 inside,
  41234 and 41235 outside) were joined through their outside ports.
- Every setting was seen on the running server through the test client: server name, password
  (none: "Server requires a password", wrong: "Incorrect password"), message of the day, start map,
  solo matches off ("This server requires at least two human players"), vote kick off ("vote kick
  disabled"), replays on and the replay limit (an older file past the limit was deleted).
- Stop: `docker stop -t 30` finished in 4-5 s, the game exited 231-329 ms after the stop request, the
  stop backup took ~200 ms. A second start kept the replays and the same settings.
- Backup + restore (`POST /api/backups`, `/api/backups/latest.0/restore`) brought deleted replays and
  `motd.txt` back. A replay being written is backed up as far as it got.
- A crash (`release-20250330` dies when a lobby admin starts while no client has loaded the map) was
  relaunched by `start.sh` in 5 s; the container kept running and players could join again.
- An empty server ran for 30 minutes without exiting.
- `make verify GAMESERVER=openra VERIFY_ARGS="--port 1234"` passes.

## Docker run example

```sh
docker run -d --name openra \
  -p 1234:1234/tcp \
  -v openra-game:/game \
  -e BIPOPS_GAMESERVER=openra \
  -e OPENRA_GAME=ra \
  -e OPENRA_SERVER_NAME="My OpenRA Server" \
  -e OPENRA_PASSWORD=secret \
  justmiles/bipops:latest
```
