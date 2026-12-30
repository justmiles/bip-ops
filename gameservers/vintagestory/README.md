# Vintage Story

Dedicated server for [Vintage Story](https://www.vintagestory.at/), the survival sandbox by Anego
Studios. It is the official Linux server (a framework-dependent .NET 10 app, ~51 MB download,
320 MB unpacked), which is not on Steam. `install.sh` downloads it from Anego's CDN at every start,
together with the .NET runtime it needs; the game files are never part of the image. Tested
2026-12-30 on 1.22.8, the newest stable version that day (1.23.0 was a release candidate).

No account or key of ours is needed: the download needs no login, and the server checks each
joining player with the Vintage Story auth server anonymously (`VerifyPlayerAuth`, left on).
Players join by address; the server is never listed in the public server list.

**Licence.** Neither the Terms of Service (https://www.vintagestory.at/tos.html, about the website
and store) nor the server download (no licence or EULA file, only `credits.txt`) says anything
about running the server as a paid host; there is no EULA page on the site (`/eula.html` is 404).
The makers sell server hosting themselves, link to a list of ~35 third-party paid hosts from their
own "Server hosting" page, and their FAQ (https://www.vintagestory.at/faq.html/) says a
"subscription based" fee to access a game server "is fine by us" (pay-to-win is not). So the terms
are silent, not forbidding. Each server downloads the game itself; nothing is redistributed.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `VINTAGESTORY_PORT` | `42420` | Game port, TCP and UDP on the same number |
| `VINTAGESTORY_VERSION` | `stable` | `stable`, `latest`, `X.Y` or `X.Y.Z` (see Install and updates) |
| `VINTAGESTORY_SERVER_NAME` | `BipOps Vintage Story Server` | `ServerName` (control characters dropped) |
| `VINTAGESTORY_DESCRIPTION` | (empty) | `ServerDescription` |
| `VINTAGESTORY_WELCOME_MESSAGE` | `Welcome {0}, may you survive well and prosper` | `WelcomeMessage`, `{0}` is the player name |
| `VINTAGESTORY_PASSWORD` | (empty) | `Password`; empty means anyone with the address can join |
| `VINTAGESTORY_MAX_PLAYERS` | `16` | `MaxClients`, 1-256 |
| `VINTAGESTORY_PVP` | `true` | `AllowPvP` |
| `VINTAGESTORY_ADMINS` | (empty) | Comma-separated Vintage Story account names given the admin role at every start; nobody is admin by default |
| `VINTAGESTORY_WHITELIST` | `false` | `true` = only whitelisted players can join (`WhitelistMode` On); not offered in the catalog |
| `VINTAGESTORY_PLAYSTYLE` | `surviveandbuild` | New worlds only: `surviveandbuild`, `exploration`, `wildernesssurvival`, `homosapiens`, `creativebuilding` |
| `VINTAGESTORY_WORLD_SIZE` | `1024000` | New worlds only: width and length in blocks, one of `1024000`, `600000`, `512000`, `384000`, `256000`, `102400`, `51200` |
| `VINTAGESTORY_SEED` | (empty) | New worlds only: a whole number (empty = random) |

## Settings (`serverconfig.json`)

The server writes a full default `serverconfig.json` itself (`--genconfig`) the first time.
After that `start.sh` edits only its own keys in place with `jq` at every start and keeps the
rest of the file (roles, player groups, anything an admin set with `/serverconfig`). Always set:
`Upnp` false, `AdvertiseServer` false, `VerifyPlayerAuth` true, `Ip` null (all addresses),
`PassTimeWhenEmpty` false, `HostedMode` false, `StartupCommands` null, and the world file path.
Invalid numbers and unknown choices fall back to the default with a warning.

Read back on the running server through the console (`/serverconfig <name>` prints the live
value): whitelist mode (`Current WhitelistMode is Off`, `On` with `VINTAGESTORY_WHITELIST=true`),
max clients (16 and 8), PvP (on/off), name (with quotes and a backslash), welcome message,
description, UPnP off and advertise off. The password never appears in any log (grepped every
log file and the container log with a test password).

**Whitelist.** Since 1.20 a dedicated server with `WhitelistMode` Default only lets whitelisted
players in, the owner included (`ServerMain`: Default counts as On when `IsDedicatedServer`). A
new customer would be locked out, so `start.sh` sets Off (1) by default; the 1.20 warning
("servers ... are invite-only (whitelisted) out of the box") no longer shows. On (2) is available
but not offered in the catalog: rejecting a player who is not on the list cannot be shown
without a client. Admins can still turn it on in game (`/serverconfig whitelistmode on`,
`/player <name> whitelist on`); `start.sh` sets it back to the env value at the next start.

**World options** (play style, size, seed) are written only while there is no world yet; they
then live in the save. Tested on a fresh world with `exploration`, `102400` and seed `777`: the
log said `Using world seed: 777`, `Create new save game data. Playstyle: exploration`, and after
a restart `Loaded existing save game data. Playstyle: exploration, Playstyle Lang code:
preset-exploration` and `World size = 102400 256 102400`. (The first boot's `World size` line is
printed before the world config is applied and shows 1024000.) Lang codes and world types come
from the play styles the survival mod ships (`creativebuilding` is a superflat world).

**Admins.** The console command `/op <name>` resolves the name with the Vintage Story auth server
(`Response from auth server: {"playeruid":"...","valid":1}`, `Ok, role Admin assigned to <name>`)
and writes the role into `Playerdata/playerdata.json`, so it works for a player who never joined
(tested with a real account name). `start.sh` sends it for each listed name once the server is
ready, one console command every 2 s (the console reads everything waiting in the pipe as one
command). A name that was listed at the previous start and is not any more gets
`/player <name> role <DefaultRoleCode>`. The `admin` role's `AutoGrant` only means "this role
has every privilege"; nobody gets it automatically.

Not offered: public listing (`AdvertiseServer` registers with the master server under the server's
own port, which differs from the outside port here), UPnP, mods.

## Install and updates

`install.sh` runs as `bipops` before every start:

1. Reads `https://api.vintagestory.at/stable.json`: every stable release with the Linux server's
   file name, CDN URL and md5.
2. Picks the target:
   - `stable` (default): the newest stable patch of the **world's own version line** (1.22.x
     for a 1.22 world); a new server gets the newest stable. A new minor version (1.22 to 1.23)
     changes a world for good (block remapping, world generation changes), so a plain restart
     never moves a world there. It logs `Vintage Story 1.23.x is out. This world stays on the
     1.22 line ...` instead.
   - `latest`: the newest stable, crossing to a new line.
   - `X.Y`: the newest stable patch of that line. `X.Y.Z`: exactly that stable release.
   - Never older than the world: `start.sh` records the newest version that ran the world in
     `/game/vintagestory-data/.world-version` (part of the backup), and an older target is
     refused; `start.sh` also refuses to launch an older install (after a restore or by hand).
3. Downloads the archive, checks the md5, unpacks into `/game/.vintagestory-install.<pid>`.
4. Reads the .NET version from the build's `VintagestoryServer.runtimeconfig.json` (10.0 for
   1.22, 8.0 for 1.21) and makes sure the newest runtime of that channel is in
   `/game/.dotnet/<channel>`: from Microsoft's release metadata
   (`https://builds.dotnet.microsoft.com/dotnet/release-metadata/<channel>/releases.json`), checked
   with its sha512, swapped in by rename. A later game version that needs a newer .NET gets its
   channel installed next to the old one, before the game is swapped, so a failed runtime download
   keeps the old game on the old runtime.
5. Runs the new build's `--version` (prints a bare `1.22.8`) on that runtime, and only then
   renames the old install away and the new one into `/game/vintagestory`.

Any failure (site down, no network, checksum, unknown version) keeps the installed build.

Tested on one volume: `1.21` installed 1.21.7 and .NET 8.0.34; with a 1.21.7 world `stable` kept
1.21.7 and logged that 1.22.8 is out; `latest` installed 1.22.8 and .NET 10.0.16 (8.0 kept);
with a 1.22.8 world `1.21.7` and `1.21` were refused; `9.9.9` (not a stable release), `bogus` and
a start with `--network none` kept 1.22.8. Full servers: a world made on 1.21.7 (.NET 8) stayed on
1.21.7 with `stable`, `latest` moved it to 1.22.8 (.NET 10) and it loaded (`Loaded existing save
game data`), and a later `1.21` was refused with the 1.22.8 server started instead. A clean first install (server + .NET) takes ~40 s;
a first start is ready in ~2 minutes from an empty volume (SteamCMD self-update, install, world
generation).

**Version mismatch:** the server refuses a client whose network version differs
(`disconnect-wrongversion`; 1.22.8 has network version 1.22.6, so 1.22.x clients match). Players
install the server's version from the Vintage Story launcher or their account page, or the
owner sets the version (`latest` to follow a new line, after everyone has updated).

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 42420 | TCP and UDP | Game (`VINTAGESTORY_PORT`, passed as `--port`) |

TCP carries the connection; UDP (since 1.20) carries positions once a joined client sends its
login token. Both bind on all addresses (`/proc/net/tcp6` listen, `/proc/net/udp6`). The server
is not listed, so the outside port can differ from the inside one. Tested with two servers at
once on one host, outside ports 41420 and 41421 both mapped to 42420 for TCP and UDP: TCP
connected through each outside port, and 5 UDP datagrams sent to 41420 and 2 to 41421 raised the
kernel's UDP `InDatagrams` counter by exactly 5 and 2 inside the matching container. The server
does not answer UDP from an unknown sender, so that counter is the proof.

## Files

| Path | Contents |
|------|----------|
| `/game/vintagestory` | The install (replaced as a whole on update) |
| `/game/.dotnet/<channel>` | .NET runtime(s) |
| `/game/vintagestory-data` | **backupdir**, the server's `--dataPath`: `serverconfig.json` (mode 600, holds the password), `Playerdata/` (roles, bans, whitelist), `bipops-save/default.vcdbs`, `.world-version`, `.bipops-admins` |
| `/game/vintagestory-data/Saves/default.vcdbs` | The live world (excluded from the backup, see below) |
| `/game/vintagestory-data/{Logs,Cache,Backups,BackupSaves}` | Logs (archived per start, pruned after 7 days), cache, the game's own backups: excluded |
| `/tmp/vintagestory-console` | FIFO on the server's stdin (console commands, one per write) |

## Backups of a live world

The world is one SQLite database in WAL mode. A file copy taken while the server writes (the
10-minute backup) can catch a checkpoint half-written, so the live `Saves/` is excluded and the
backups hold `bipops-save/default.vcdbs` instead:

- While the server runs, a loop takes a consistent copy as soon as the server is ready (so a
  brand-new world has one for its first backup; before this a backup in a new world's first 10
  minutes held no world and its restore did nothing), then every 10 minutes when the world or its
  WAL changed, with SQLite's online backup API (`world-copy.py copy`: a read transaction on the
  live file, opened read-only; the server keeps writing), checks it (`quick_check`) and renames
  it into place.
- After a clean stop the server has merged its WAL into the database (no `-wal` left), so the copy
  is a hard link to the stopped world: instant, inside the stop grace. The next start turns it
  back into a separate file before the server opens the world. After a crash (WAL left) the stop
  takes a full SQLite copy instead.
- `start.sh` records the copy's inode, size and mtime. A copy that differs at the next start
  came from a restore: it passes `integrity_check`, the live world moves to
  `/game/.vintagestory-world-before-restore/`, and the copy becomes the live world.

## Stop

The server handles SIGTERM itself: `Server termination event SIGTERM received. Shutting down
server`, saves (`World saved! Saved N chunks ...`), and exits (`Stopped the server!`). `start.sh`
runs it in the background, forwards the stop TERM, waits, then makes the backup copy. Measured
with `docker stop -t 30` on the test image (catalog grace `S6_KILL_GRACETIME=20000`):

- New world (12 MB): game gone in 5.4 s, whole stop with the backup 5.6 s.
- Grown world (4,400+ force-loaded chunk columns, 62 MB `.vcdbs`, 1.32 GiB RAM): `World saved!
  Saved 397 chunks, 100 mapchunks` after 6 s, game gone in 7.6 s, copy linked, stop backup 1.4 s,
  9.1 s in total. The next start loaded the same world (time of day set before the stop kept), and
  the snapshot's `bipops-save/default.vcdbs` had the same md5 as the stopped world.
  A second stop of that world (chunks unloaded) took 2.7 s.

The world is a database written transactionally, so a KILL past the grace loses only what was not
saved yet (autosave every 5 minutes), never the world.

## Backup and restore

Tested on the running server: a backup through the management API (`POST /api/backups`) held the
loop's copy (same md5, `integrity_check` ok), and `Saves/`, `Logs/` and `Cache/` were not in it.
Restore test: backup at in-game 08:00, `/time set night` and `/autosavenow` (20:00 saved), restore
of `latest.0` through the API: the stop linked the 20:00 world, the restore put the 08:00 copy
back, `start.sh` logged `Restored world loaded from the backup` and the server said `Server time:
1. May, Year 0, 08:00`; the replaced world was in `/game/.vintagestory-world-before-restore/`.
Player roles came back with `Playerdata/`. The same test on a brand-new world, with the backup
taken seconds after the first ready line, also came back to 08:00.

## Resources

Measured on the test host (Xeon Gold 6254): an empty new world uses ~1.03 GiB for the container
right after start and ~1.06 GiB after 20 minutes, then stays flat (38 minutes empty, no exit or
restart), at ~10% of one core (the world does not tick time while empty, `PassTimeWhenEmpty`
false). The grown test world used ~1.3 GiB. The Vintage Story wiki gives 1 GB plus ~300 MB per
player; world generation runs on one worldgen thread next to the main thread.

## Players and readiness

`metrics` is `strategy: none` with a ready line, so no player count is reported until a real
client has joined and idle shutoff never stops this server. The join and leave lines in the code
are `<name> <remote endpoint> joins.` (`ServerMain`, `[Server Event]`) and `Player <name> left.`
(chat broadcast; not confirmed in the server log without a client); the console `/list clients` prints
`List of online Players` and one line per player. Switch to `logregex` (or a console poll) once a
real join log exists.

Ready line: `Dedicated Server now running on Port 42420 and all ips!`, printed after the spawn
chunks are generated or loaded and both sockets are bound.

## Docker run example

```sh
docker run -d --name vintagestory \
  -e BIPOPS_GAMESERVER=vintagestory \
  -e VINTAGESTORY_SERVER_NAME="My World" \
  -e VINTAGESTORY_PASSWORD=secret \
  -e VINTAGESTORY_ADMINS=myname \
  -p 42420:42420/tcp -p 42420:42420/udp \
  -v vintagestory-game:/game \
  justmiles/bipops:latest
```
