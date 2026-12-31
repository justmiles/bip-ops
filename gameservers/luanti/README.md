# Luanti (Minetest)

Dedicated server for [Luanti](https://www.luanti.org/) (called Minetest until 2024), the open
source voxel engine, with one of three games: **VoxeLibre** (default), **Mineclonia** or
**Minetest Game**. Not on Steam. Tested 2026-12-30/31 on Luanti 5.18.1, the newest release that
day, with VoxeLibre 0.92.4, Mineclonia 0.125.0 and Minetest Game 2026-08-17.

No account or key is needed anywhere: the engine is built from source, the games download from
ContentDB without a login, and Luanti has no global accounts (each server keeps its own).
Players need only the free Luanti client; the server sends them the game when they join.

## Licences

| What | Licence | Paid hosting |
|------|---------|--------------|
| Luanti engine (code) | LGPL-2.1-or-later | allowed (`LICENSE.txt` in the engine repo) |
| Luanti media (logo, builtin textures) | CC BY-SA 3.0 / 4.0 | allowed with attribution |
| VoxeLibre (`Wuzzy/mineclone2`) | code GPL-3.0-or-later, media CC BY-SA 4.0 | allowed |
| Mineclonia (`ryvnf/mineclonia`) | code GPL-3.0-or-later, media CC BY-SA 4.0 | allowed |
| Minetest Game (`Luanti/minetest_game`) | code LGPL-2.1-or-later, media CC BY-SA 3.0 | allowed |

Licences of the games are ContentDB's `licenses` field, checked against the files: every licence
file and readme in the three downloads was searched for "non-commercial", "NC", "all rights
reserved", "proprietary" and "personal use". The only hits were the GPL/LGPL texts themselves, a
CC BY 3.0 icon set ("All rights reserved. These icons are licensed under a Creative Commons
Attribution 3.0 License", VoxeLibre `mcl_hamburger`) and the BSD `minetestmapper` tool. No game has
a non-commercial part. Nothing is redistributed by BipOps: each server downloads its game itself,
and the engine source is public (the image only contains the build).

## Where the server comes from

Luanti publishes no plain Linux server download: its official image
(`ghcr.io/luanti-org/luanti:<version>`) is Alpine (musl), so its binary does not run on our
glibc base image, and Ubuntu 24.04's `minetest-server` package is 5.8.0. The image therefore
**builds the tagged upstream source** in a Dockerfile stage (`luanti-builder`):
`git clone --branch 5.18.1`, checked against the tag's commit
(`d4692a50d06084b2ad422a8c6b050693563225af`; a moved tag fails the build), server only
(`BUILD_CLIENT=FALSE`), LuaJIT, cURL, SQLite backends only (no PostgreSQL/LevelDB/Redis/ncurses),
bundled GMP and JsonCpp, installed to `/opt/luanti` (5.3 MB). The runtime libraries come from the
late `apt-get` layer (`libluajit-5.1-2 libsqlite3-0 libzstd1 libcurl4t64 zlib1g`); `ldd` shows no
missing library. A new Luanti version is a change of the two `ARG`s plus a runtime release.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `LUANTI_PORT` | `30000` | Game port (UDP), passed as `--port` and `port` |
| `LUANTI_GAME` | `voxelibre` | Game of a **new** world: `voxelibre`, `mineclonia` or `minetest_game`. An existing world keeps its own game |
| `LUANTI_SERVER_NAME` | `BipOps Luanti Server` | `server_name` |
| `LUANTI_DESCRIPTION` | (empty) | `server_description` |
| `LUANTI_MOTD` | (empty) | `motd`, sent to each player at join |
| `LUANTI_MAX_PLAYERS` | `16` | `max_users`, 1-200 |
| `LUANTI_PASSWORD` | (empty) | `default_password`: the password a **new** account must give at its first join (see Passwords) |
| `LUANTI_ADMIN_NAME` | (empty) | Admin player name (`name`); only with `LUANTI_ADMIN_PASSWORD` |
| `LUANTI_ADMIN_PASSWORD` | (empty) | Password of the admin account, written into the world before the server starts |
| `LUANTI_DAMAGE` | `true` | `enable_damage` |
| `LUANTI_PVP` | `true` | `enable_pvp` |
| `LUANTI_CREATIVE` | `false` | `creative_mode` |
| `LUANTI_SEED` | (empty) | New worlds only: `fixed_map_seed`, a whole number (empty = random) |
| `LUANTI_DISALLOW_EMPTY_PASSWORD` | `false` | `disallow_empty_password`; not offered in the catalog |

Not offered: `server_announce` (stays `false`: the server list registers the server's own port,
30000, not the outside port, and the list checks the address back), map generator (`mg_name`:
VoxeLibre and Mineclonia forbid `v6`, and the default `v7` suits all three), mods.

## Settings (`minetest.conf`)

`start.sh` writes `/game/luanti-data/minetest.conf` (mode 600) from the environment at every start;
changes made there are lost. Each value is one line: control characters (line breaks included) are
dropped and spaces trimmed, and a value of `{` or one starting with `"""` (which the engine would
read as a settings group or a multi-line value) is dropped. Since the engine splits each line at
the first `=` only, `=` and `#` inside a value are kept as text. Tested with a name of
`Bob's "Test" #1` + newline + `max_users = 99` and a MOTD with `\r\n name = hacker`: the running
server read back `server_name=[Bob's "Test" #1max_users = 99]`, `max_users=[2]` and `name=[Owner]`,
and the client showed the MOTD as one line.

Every offered setting was read back on the running server (a test-only world mod logged
`core.settings` values, each joining player's privileges, `core.is_creative_enabled` and HP; it is
not part of the image) and shown with the real client:

- **Name, description, MOTD, max players, damage, PvP, creative, admin name**: read back as set
  (`server_name`, `server_description`, `motd`, `max_users`, `enable_damage`, `enable_pvp`,
  `creative_mode`, `name`). The MOTD reached the client (`# Server: Welcome! ...`).
- **Max players 2**: with two players on, a third got `Access denied. Reason: Too many users`
  (server: `erin tried to join ..., but the user limit was reached`).
- **Damage off** (VoxeLibre): a fall-damage `set_hp(-2)` left HP at 20; **on**: 20 -> 18.
- **PvP**: the engine drops a player-on-player punch when `enable_pvp` is false, before any game
  code. Minetest Game, PvP on: `on_punchplayer carol -> dave damage=4`, HP 18 -> 14; PvP off: no
  callback, HP 20 -> 20.
- **Creative**: `core.is_creative_enabled` true/false per player as set; VoxeLibre and Mineclonia
  take their default game mode from `creative_mode` (`mcl_gamemode`).
- **Seed**: a new world takes it; an existing world keeps the seed in `map_meta.txt` (with 12345
  set on an existing world the server still reported its own seed). `fixed_map_seed` is only
  written for a new world.

## Passwords and admin

Luanti has no global accounts: the first join with a name creates that account on this server with
the password the player typed (SRP verifier in `world/auth.sqlite`).

- **Join password** (`default_password`): a new name must give this password at its first join
  (`carol` with a wrong password: `Access denied. Reason: Invalid password`; with the join password
  she joined). It then is that player's own password, which they can change in the client. Existing
  accounts are not affected and log in with their own password (`alice` joined with hers while a
  join password was set). It is not a server password for everyone.
- **Admin**: whoever is named in `name` gets every privilege, and with the stock engine whoever
  joins first with that name owns the account. To stop a stranger from claiming it, `start.sh`
  writes the account into `world/auth.sqlite` **before the server starts**, with an SRP verifier of
  `LUANTI_ADMIN_PASSWORD` computed exactly as the engine does (`luanti-db.py set-admin`: lowercase
  name, 16-byte salt, SHA-256, the 2048-bit SRP group), and sets the password again at every start.
  A new world gets its `world.mt` (all four backends `sqlite3`) and the account before its first
  start. Tested: `Owner` with a wrong password was refused (`supplied wrong password`), with the
  admin password it joined with `ban,basic_privs,kick,maphack,password,privs,server,...`. Without
  a password, no admin is set (warning in the log). Nobody is admin by default.
- The engine stores the admin's privileges in the account, so a removed admin name would keep them:
  `start.sh` remembers the last admin (`.bipops-admin`) and resets a removed or changed one to
  `interact,shout` (the engine's `default_privs`). Tested: after the admin name was removed,
  `Owner` joined with `interact,shout`.
- Passwords never reach the log: they are only in `minetest.conf` (mode 600), never on the command
  line, and the log filter masks both values should a line carry them (grepped the whole container
  log with test passwords set: no hit).

## Install and updates

`install.sh` runs as `bipops` before every start and installs the world's game:

1. An existing world keeps its game (`gameid` in `world/world.mt`); `LUANTI_GAME` only picks the
   game of a new world. A world is never opened with another game: `start.sh` launches the world's
   own game and logs `this world was made with voxelibre; the game setting (mineclonia) only
   applies to a new world`.
2. Reads the package's releases from ContentDB (`https://content.luanti.org/api/packages/<author>/
   <name>/releases/`, newest first) and takes the newest one whose `min_minetest_version` this
   engine meets.
3. Downloads it, checks the **sha256** ContentDB lists for the release, unpacks it next to the
   installed copy and checks `<folder>/game.conf` is there, then swaps it in with two renames.
   `/game/luanti/games/.<folder>.release` records the installed release.
4. Any failure (ContentDB down, bad checksum, no matching release) keeps the installed copy; with no
   copy at all `start.sh` refuses to launch.

| Key | ContentDB package | Folder | gameid | Size |
|-----|-------------------|--------|--------|------|
| `voxelibre` | `Wuzzy/mineclone2` | `mineclone2` | `mineclone2` | 84 MB zip, 122 MB |
| `mineclonia` | `ryvnf/mineclonia` | `mineclonia` | `mineclonia` | 29 MB zip, 87 MB |
| `minetest_game` | `Luanti/minetest_game` | `minetest_game` | `minetest` (the engine drops `_game`) | 3 MB zip, 10 MB |

**Engine version and worlds.** The engine comes with the image. `start.sh` records the newest
engine version that ran the world in `/game/luanti-data/.world-version` (backed up) and refuses to
open the world with an older engine (an image rollback, or a restore from a newer server).

**Client versions.** The 5.18.1 server accepts network protocol 37-54, i.e. clients from 5.0 to
5.18 (newer clients negotiate down while they still support 54). The games set a floor: VoxeLibre
and Mineclonia need engine 5.10+, and Mineclonia warns clients older than 5.9 ("Outdated Client
version detected!"). Tested with a 5.10.0 client (built from the tag): it joined the Minetest Game
and the Mineclonia server. The join instructions ask for 5.10 or newer, the newest being best.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 30000 | UDP | Game (`LUANTI_PORT`) |

The server binds `[::]:30000` (IPv4 and IPv6). The server is not listed, so the outside port can
differ from the inside one. Tested with three servers at once on one host, outside ports 41300,
41301 and 41302 mapped to 30000 in separate containers: each answered the UDP handshake probe
below through its own outside port, and real clients joined through 41300 and 41302.

**Handshake probe without a client:** a Luanti low-level packet `4f457403 0000 00` (protocol id,
peer 0, channel 0) + `03 ffdc` (reliable, seqnum 65500) + `01` (original) + `0002` (TOSERVER_INIT)
+ `1d 0000 0025 0036` (serialization 29, compression 0, protocol 37-54) + `0005 "probe"` gets three
replies: an ACK, a `SET_PEER_ID` and `TOCLIENT_HELLO`.

## Files

| Path | Contents |
|------|----------|
| `/opt/luanti` | The engine (`bin/luantiserver`, `share/luanti/builtin`), in the image |
| `/game/luanti/games/<folder>` | The installed game (replaced as a whole on update) |
| `/game/luanti-data` | **backupdir**: `minetest.conf` (mode 600), `world/`, `bipops-save/`, `.world-version`, `.bipops-admin`, `.bipops-save-stat` |
| `/game/luanti-data/world` | `world.mt`, `map_meta.txt` (seed, mapgen), `env_meta.txt` (time), `ipban.txt`, the game's own text files, and the live SQLite databases (WAL mode) `map.sqlite`, `players.sqlite`, `auth.sqlite` (logins, privileges), `mod_storage.sqlite`; excluded from the backup with their `-wal`/`-shm`/`-journal` files |

`LUANTI_USER_PATH=/game/luanti`; the server runs with `--logfile ""` (no `debug.txt`, which grows
without limit): all output goes to the container log.

## Backups of a live world

The engine writes the four databases in transactions while it runs (changed map blocks every
~5 s). A file copy taken mid-transaction could
be damaged, so the live `world/*.sqlite` (and journals) are excluded from the backup and the
backups hold `bipops-save/*.sqlite` instead (the same approach as Vintage Story):

- While the server runs, a loop takes a consistent copy of each database once the server is ready
  (a new world has copies for its first backup) and then every 5 minutes when one changed, with
  SQLite's online backup API (`luanti-db.py copy`), checks it (`quick_check`) and renames it into
  place. A backup therefore holds the databases as of at most ~5 minutes before it.
- **WAL mode.** The engine never sets a journal mode, so its databases use SQLite's rollback
  journal, where a reader blocks the writer's commit, and the engine gives up on a database locked
  for more than 3 s (`BUSY_FATAL_TRESHOLD`). `start.sh` puts the existing databases in WAL mode before
  every launch (`luanti-db.py wal`; the mode is stored in the file and the engine keeps it), so a
  copy never blocks the server. See Stop for measured copy times. It never creates a database
  file: the engine makes its tables only in a file it creates itself (an empty pre-made file
  aborted a new world with `no such table: entries`). So a new world's first session runs in the
  engine's default mode, and until its next start the loop skips copying a database over 64 MB
  in that mode (the backup then holds the copy from the ready line).
- After a clean stop no journal is left, so the copies are hard links (instant). The next start
  turns them back into separate files before the server opens the world. After a crash (journal
  left) the stop takes SQLite copies instead.
- `start.sh` records the copies' inode, size and mtime. Copies that differ at the next start came
  from a restore: they pass `integrity_check`, the live databases move to
  `/game/.luanti-world-before-restore/`, and the copies become the live world.

## Backup and restore

Tested twice through the management API on a running VoxeLibre server (before and after the WAL
change): a new player `frank` joined; once the loop's copy of `auth.sqlite` held him, `POST
/api/backups` took `latest.0` (it held `bipops-save/*.sqlite` and the world's text files, not the
live databases). Then `gina` joined (live accounts: `... frank gina`) and `POST
/api/backups/latest.0/restore` ran: the stop linked the copies, the restore put the snapshot back,
`start.sh` logged `Restored world loaded from the backup (the replaced databases are in
/game/.luanti-world-before-restore)`, and the live accounts were `... frank` again without `gina`.
`frank` then logged in with his password, and a wrong password was refused.

## Stop

The server saves and exits on SIGTERM (`got SIGTERM, shutting down`, `Server: Shutting down`).
`start.sh` forwards the stop TERM, waits, then links the copies. The log filter ignores the stop
TERM (bip-stop-game TERMs every `bipops` process) and ends at end of file, so the shutdown lines
reach the log. Measured with `docker stop -t 30` (catalog grace `S6_KILL_GRACETIME=15000`):

- New VoxeLibre world after two players had visited (3 MB map): game gone in 2.9 s, whole stop
  with the backup 3.1 s. Every database copy was a hard link with the same md5 as the world.
  Player state survived restarts (HP 18 at the next join after a fall to 18).
- Grown VoxeLibre world (130 MB `map.sqlite`, stopped while generating map at full speed): `Server:
  Shutting down` at once, game gone after 8.7 s (the engine finishes its map generation threads),
  copies linked, stop backup 0.7 s, 9.4 s in total. `bipops-save/map.sqlite` in the stop snapshot
  (`latest.0`) had the same md5 as the stopped world.
- The same grown world idle: game gone after 1.05 s, 1.5 s in total.

The databases are written transactionally, so a KILL past the grace loses only what was not saved
yet (the engine saves changed map blocks every ~5 s), never the world.

**Copy times** (SQLite online backup, under the test host's 15 MB/s write cap, so mostly the cap):
69 MB map 5.3-5.8 s, 119 MB 9.8 s (while the server generated map at full speed), 123 MB 10.1 s;
the other databases 0.2-0.4 s. In WAL mode no copy logged a lock warning. Before WAL, the same copy
of a 40 MB map made the server log `SQLite3 database has been locked for 250 ms; this causes lag.`

## Players and readiness

`strategy: logregex` with a `count_pattern`. The server logs the full player list on every join and
leave, e.g. `ACTION[Server]: bob [::ffff:172.17.0.1] joins game. List of players: alice bob` and
`ACTION[Server]: bob leaves game. List of players: alice ` (`times out.` instead of `leaves game.`
for a lost connection). The join list includes the joining player; the leave list no longer has the
leaving one. `start.sh`'s log filter counts the names (deduplicated, the leaving player never
counted) and prints `[bipops] Players online: N` after each such line, plus `Players online: 0` at
every launch and exit, so a crash never leaves a stale count. Shown with real Luanti 5.18.1
clients (headless, built from the tag with `video_driver=null`): two clients on, svc-metrics
`active_player_count` 2; one left, 1; both left, 0.

Ready line: `ACTION[Main]: Server for gameid="mineclone2" listening on [::]:30000.`, printed after
the game's mods are loaded and the UDP socket is bound; a client joined seconds after it.

## Resources

Measured on the test host (Xeon Gold 6254), whole container (`docker stats`), empty servers:

| Game | Fresh world, empty | Notes |
|------|--------------------|-------|
| VoxeLibre | ~0.30-0.35 GiB | 0.53 GiB and one full core while generating map |
| Mineclonia | ~0.54 GiB | 0.66 GiB after a client had visited; 46 minutes empty, no exit |
| Minetest Game | ~0.05-0.08 GiB | |

~9% of one core when empty. A Mineclonia server ran 46 minutes empty with no exit or restart
(one ready line, `RestartCount` 0). Memory grows with the map blocks loaded around each player;
the engine runs the game on one main thread plus map generation threads. A first start from an
empty volume (SteamCMD self-update, game download, new world) is ready in 72-89 s.

## Docker run example

```sh
docker run -d --name luanti \
  -e BIPOPS_GAMESERVER=luanti \
  -e LUANTI_GAME=voxelibre \
  -e LUANTI_SERVER_NAME="My World" \
  -e LUANTI_ADMIN_NAME=myname -e LUANTI_ADMIN_PASSWORD=secret \
  -p 30000:30000/udp \
  -v luanti-game:/game \
  justmiles/bipops:latest
```
