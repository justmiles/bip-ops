# Unvanquished

Dedicated server for [Unvanquished](https://unvanquished.net/), the free and open source team
shooter with base building (humans against aliens) on the Daemon engine. It runs the official
release's own **Linux x86_64 dedicated server** (`daemonded`, native, headless; the game logic
runs in the engine's NaCl sandbox as the normal `bipops` user, with no extra container rights).
Unvanquished is not on Steam: `install.sh` downloads the release zip from the project's GitHub
releases, so the game files are never part of the image. Tested 2026-12-31 on Unvanquished 0.56.2
(the newest release).

No account is needed to download, to run the server, or to join it: players get the free game
from https://unvanquished.net/download/ and join by address. **Players need the 0.56.2 client.**
The server tells each client the exact packages (name, version and checksum) it plays with, and
it hands out no downloads, so an older or newer client cannot join.

## Maps offered

**Only eight of the eleven stock maps are offered: Antares, Forlorn, Parpax, Plat23,
Spacetracks, Station15, Thunder and Vega.** Chasm, Perseus and Yocto are not installed (see
Licences). The players' clients still have all eleven; the server never loads the other three.

- `install.sh` unpacks only the eight map packages (`map-<name>_<version>.dpk`) and refuses an
  install with any other set.
- `start.sh` refuses to start when the install's `pkg/` holds any other map package or any file
  that is not a `.dpk`, and empties the home dir's `pkg/` (the engine's second package path; the
  server downloads nothing, so nothing belongs there).
- The engine loads a map only from its `map-<name>` package: a loose `maps/chasm.bsp` copied into
  the home dir gave `Can't find map chasm`.
- Votes check the installed maps: with the real 0.56.2 client, `callvote map chasm`, `callvote
  map perseus` and `callvote nextmap yocto` were refused (`map 'chasm' could not be found on the
  server`), and `callvote map vega` passed and changed the map. The admin console (rcon) is not
  offered and nobody has game admin rights (see Admin), so no other command can load a map.
- Settings only take names from the eight (a name outside them is dropped with a warning).

Splitting the packages does not break the version match: the eight maps and every other package
are the release's own files, unchanged (each checked against the release's `pkg/md5sums`), and a
real 0.56.2 client that has all eleven maps joined, played on Vega and Plat23 and followed map
changes by vote and by the rotation.

## Licences

`COPYING.txt` in the base package puts the code under the GPL and the media under CC BY-SA 2.5.
Each map's credits are in `about/map-<name>.txt` inside its package, and texture sets carry their
own licence files. Checked in the 0.56.2 release (JUST-371): every map credit file, every licence,
readme and credits file in the `map-*`, `res-*`, `tex-*` and base packages.

| Files | Licence |
|-------|---------|
| Engine and game code | GPL (`GPL.txt`), two BSD files |
| Base package media, `res-*` (models, sounds, voices, soundtrack) | CC BY-SA 2.5 (the base package's `COPYING.txt`) |
| The eight offered maps, `tex-*` texture sets | CC BY-SA 2.5/3.0/4.0, CC BY 3.0, CC0, MIT or GPL, per each package's credits |
| **map-chasm** (not installed) | its ambient sound is CC BY-NC, two more sounds CC Sampling Plus 1.0 |
| **map-perseus, map-yocto** (not installed) | Lunaran's q4power textures (`textures/*_q4power_src/q4power.txt`): "You MAY NOT commercially exploit this file or its contents in any way" |

The non-commercial files are only inside those three map packages; no other package depends on
them.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `UNVANQUISHED_PORT` | `27960` | Game port, UDP (`net_port`) |
| `UNVANQUISHED_SERVER_NAME` | `BipOps Unvanquished Server` | `sv_hostname`. `"` becomes `'`, `;` becomes `,`, `\` becomes `/`, `$` is dropped (see Free text) |
| `UNVANQUISHED_MOTD` | `Welcome! Have fun.` | `g_motd`, shown to joining players |
| `UNVANQUISHED_PASSWORD` | (empty) | `g_password`: join password. Empty: anyone with the address can join |
| `UNVANQUISHED_MAX_PLAYERS` | `16` | `sv_maxclients`, 2-24 (the project advises no more than 24). Bots use these slots too (see Bots) |
| `UNVANQUISHED_TIME_LIMIT` | `45` | `timelimit`, minutes per match, 0 (none) to 180 |
| `UNVANQUISHED_START_MAP` | first map of the rotation | Map at each start: one of the eight |
| `UNVANQUISHED_MAP_ROTATION` | all eight, in the order above starting with `plat23` | Maps played in turn after each match, comma- or space-separated, from the eight |
| `UNVANQUISHED_BOTS` | `0` | `g_bot_defaultFill`: bots per team, 0-12; at most (max players - 1) / 2 |
| `UNVANQUISHED_BOT_SKILL` | `5` | `g_bot_defaultSkill`, 1 (easiest) to 9 |
| `UNVANQUISHED_TEAM_BALANCE` | `true` | `g_teamForceBalance 1`: a player cannot join the team that already has more players (bots not counted) |

Invalid values fall back to the default with a warning in the log. Each setting was shown to take
effect on the running server: name, MOTD, password (a client without it got `Invalid password`,
one with it joined), max players (with 2 slots, one player and one bot, a second client got
`Server is full.`), time limit (a 1-minute limit ended the match and the rotation moved from Vega
to Plat23 with a client on), start map and rotation (server log `Map:` lines), bots and skill
(bots joined both teams; `getinfo` counted them apart), team balance (with one player on the
humans, a second one asking for the aliens team got "The alien team has too many players" while
the first had moved there).

**Map rotation.** The game reads its rotation file (`maprotation.cfg`) from the base package
before the home dir, and the stock one names Perseus and Yocto, so it fails to load here
(`rotation map "perseus" doesn't exist`, two warnings at each map load, harmless). The rotation is
made with `g_nextMap` instead: at every map load the game runs `config/map/default.cfg` and then
`config/map/<map>.cfg` from the home dir, and `start.sh` writes one per rotation map that sets
`g_nextMap` to the map after it (a map voted in from outside the rotation goes back to the first).
A passed `nextmap` vote still wins for the next map.

**Bots** (`g_bot_defaultFill N`) fill each team to N at the start of each match and leave one by
one as players join a team. They use player slots, and a player needs a free slot to connect, so
the bots of both teams are capped at max players - 1 together. They play with nobody on. They are
never counted as players (see Ready and players).

**Free text.** `server.cfg` is console commands: a line break or `;` outside quotes ends a
command, `//` starts a comment, and `$name$` is replaced with that setting's value, inside quotes
too. Inside quotes `\"`, `\\`, `\$` and `\;` are escapes (checked on the 0.56.2 console: `"a\"b;
echo X"` read back as `a"b; echo X`, `"p\$sv_hostname\$q"` stayed literal, `"p$sv_hostname$q"`
expanded). So every text value has control characters removed, `\`, `"` and `$` escaped, and is
written in quotes. Tested with the MOTD `motd"; quit; echo "$g_password$ ^1red`: nothing ran and
the password was not shown. The server name goes into the server info string, where `\`, `;` and
`"` are not allowed (the engine would drop the whole name), so they are replaced; tested with
`Evil"; quit; echo "x $sv_hostname$`: the real client joined, showed the name and stayed. Ports and
the player limit go on the command line as numbers.

The join password is in `config/server.cfg` (mode 600, rewritten at every start, left out of the
backup), never on the command line; the server never printed it (grepped the whole log of a test
with a password set), and `run-masked.sh` masks it in the log in case.

## Files

| Path | Contents |
|------|----------|
| `/game/unvanquished/` | The release's Linux server: `daemonded`, `nacl_helper_bootstrap`, `nacl_loader`, `irt_core-amd64.nexe`, `pkg/*.dpk` (base, `res-*`, `tex-*` and the eight maps; 466 MB), `.bipops-version` |
| `/game/unvanquished-data/` | The server's home dir (`-homepath`) and the **backupdir** |
| `.../game/games.log` | Match log (joins, teams, kills, votes, map changes), appended across starts |
| `.../game/stats/gameplay/*.log` | Per-match gameplay statistics |
| `.../game/admin.dat` | Bans and admin levels, written by the game only when one is made (no file on a new server) |
| `.../config/server.cfg`, `config/map/*.cfg` | Written by `start.sh` at every start (left out of the backup; `server.cfg` holds the password) |
| `.../game/maps/*.navMesh` | Bot navigation meshes, made by the server per map the first time bots play it (a cache; left out of the backup) |

`sgame-amd64.nexe` (the game logic, extracted from the base package at every start), the engine's
own logs and `crashdump/` are left out of the backup as well.

## Install

`install.sh` runs at every start as `bipops`:

- The version and the sha512 of the release zip are **pinned** (`VERSION=0.56.2`); the release's
  own `unvanquished_<version>.sha512sum` must agree when it can be read. The zip is
  `https://github.com/Unvanquished/Unvanquished/releases/download/v<version>/unvanquished_<version>.zip`
  (627 MB, every system's engine plus the packages; no account).
- Nothing is downloaded when the pinned version is installed. A cut download stays in
  `/game/.unvanquished-download` and is resumed at the next start (`curl -C -`); the installed
  version stays in place until a checked new one is unpacked next to it and swapped in.
- Only the Linux amd64 server (from the inner `linux-amd64.zip`) and the packages are unpacked:
  466 MB on disk; the zip is deleted afterwards. The disk needs ~1.1 GB free for the first install.
  Every package is checked against the release's `pkg/md5sums`.
- `start.sh` checks the install again (update-game ignores `install.sh`'s exit status).

Three clean installs in a row from empty volumes at the 15 MB/s test write cap: ready 140 s, 222 s and 179 s
after the container start (download ~15 s, unpack ~40 s, the rest is steamcmd's
self-update and the boot). A start with the version installed is ready ~5 s after steamcmd.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| `UNVANQUISHED_PORT` (27960) | UDP | Game and server info queries |

The outside port does not have to match: a client joined through host port 37960 mapped to 27960
inside, and two servers on one host (each 27960 inside, different host ports) ran side by side.
**The engine moves to the next port on its own when its port is taken** (`bind: Address already in
use`, then `Opening IP socket: 0.0.0.0:27961`). `unvanquished-filter.pl` records the port the
engine really opened and `start.sh` stops the server with an error (exit 1) when it is not the
configured one (tested with the port held by another process). IPv6 is off (engine default).

## Public list and outside services

`server.private 1`: the server sends no heartbeats to Unvanquished's master servers, so it is not in
the in-game server list, but still answers status requests. Players join by address (in game:
**Play**, **Connect to server**, or the console command `/connect <address>:<port>`). Listing is not
offered: a test server with `server.private 0` sent its heartbeats, yet after two minutes neither
`master.unvanquished.net` nor `master2.unvanquished.net` listed it (`getservers 86 empty full`), since
from behind NAT the master's check cannot reach the game port. It may work where the outside port
matches; untested.

Downloads are off: `sv_allowDownload 0` (from this server) and `sv_wwwDownload 0` (from
`dl.unvanquished.net`), since every 0.56.2 client already has every package. With that, the server
contacts nothing outside (the engine still starts its DNS resolver thread, which stays idle).

## Admin

The remote console (`rcon.server.password`) stays **empty**, so nobody has it. It runs any console
command: `exec`, `writeconfig`/`condump` (write files in the home dir), `set` on any setting (port,
password, `fs_extrapaks`, `vm.sgame.type`), `map`, `quit`. That is more than a server owner needs,
so it is not offered.

The game's own admin system (`g_admin`, levels in `game/admin.dat`, commands such as `!kick`,
`!ban`, `!mute`, `!putteam`, `!changemap`) is the safer choice: it runs only game commands and
`!changemap` only loads installed maps. It is not set up by BipOps yet: on a new server nobody has a
level above the default, so it is not offered as a setting. Players can still vote (kick, map,
next map, draw, bots, ...): `g_allowVote` is on, and every vote that names a map checks it is
installed.

## Stop and save

The engine handles SIGTERM itself: it prints `Quitting`, shuts the match down (`ShutdownGame`,
which writes the last lines of `games.log`) and exits, also when the sandboxed game logic gets the
TERM at the same time (`bip-stop-game` signals every process). `start.sh` forwards TERM and kills
the server only if it is still there after 8 s. Measured with `docker stop -t 30` and a player on:
the game exited 334 ms after the stop request, the stop backup took 208 ms, the whole stop 550 ms;
`games.log` was written during the stop and its md5 matched the copy in
`/backups/snapshots/latest.0`. A second start kept the data and the same settings. A restore
(`bip-restore latest.0`) of a corrupted `games.log` brought the snapshot's copy back and relaunched
the game.

## Ready and players

`start.sh` asks the server for its info over UDP (`getinfo`, what the server browser sends; no login)
every 2 s until it answers with a map loaded on the configured port, then prints
`[bipops] Unvanquished server ready: <map>, players can join on UDP port <port>`. Every 30 s it asks
again and prints `[bipops] Players online: N` on a change (and every 10 minutes), from the reply's
`clients` field, which the engine fills with connected humans only (bots are in `bots`). Tested with
the real 0.56.2 client: 6 bots and nobody on read 0; one client joining read 1, two read 2; the
ready line came only once a client could join. Server output starting with `[bipops` is indented by
the filter, so no chat or name can fake those lines.

## Resources

Measured on 0.56.2 (`docker stats`, whole container): 22 bots (skill 9, 11 per team, the most 24
slots allow) on Station15, the largest map, 100-115 MiB and 10-28% of one core (3 minutes, 18 samples, median 23%); an empty
server ~75 MiB and 12-16% of one core (the engine runs its frames with nobody on). The first match with bots on a map spends
~10-60 s of one core making the bot navigation meshes (cached in `game/maps/`). An empty server ran for
30 minutes without exiting (see the issue for the run).

## Docker run example

```sh
docker run -d --name unvanquished \
  -e BIPOPS_GAMESERVER=unvanquished \
  -e UNVANQUISHED_SERVER_NAME="My Unvanquished Server" \
  -e UNVANQUISHED_PASSWORD=secret \
  -e UNVANQUISHED_BOTS=3 \
  -v unvanquished-game:/game -v unvanquished-backups:/backups \
  -p 27960:27960/udp \
  justmiles/bipops:latest
```
