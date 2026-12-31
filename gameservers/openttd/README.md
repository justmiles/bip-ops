# OpenTTD

Dedicated server for [OpenTTD](https://www.openttd.org/), the open-source transport simulation
game (a re-implementation of Transport Tycoon Deluxe). It runs the project's own **generic Linux
build** (native x64, ~24 MB download, ~70 MB unpacked) with the **OpenGFX** base graphics. Both
come from OpenTTD's CDN, `cdn.openttd.org`, not Steam; `install.sh` downloads them at every
start, so the game files are never part of the image. Tested 2026-12-31 on OpenTTD 16.0 (released
2026-12-19, the newest stable) with OpenGFX 8.0.

No account is needed to download, to run the server, or to join it. The original Transport
Tycoon Deluxe graphics, sounds and music are never used: the server finds only OpenGFX.

**Licences.** OpenTTD is GPL-2.0 (`COPYING.md` in the download; its README lists a few
third-party parts under Zlib, MIT, Boost and Unicode licences). OpenGFX 8.0 is GPL-2.0
(`license.txt` and `readme.txt` section 5.0 in the download). The GPL allows running them as a
paid hosting service.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `OPENTTD_PORT` | `3979` | Game port, TCP (game) and UDP (LAN discovery) |
| `OPENTTD_VERSION` | `stable` | `stable` follows `https://cdn.openttd.org/openttd-releases/latest.yaml` (checked at each start), or a release such as `15.1` |
| `OPENTTD_SERVER_NAME` | `BipOps OpenTTD Server` | `network.server_name` (control characters dropped) |
| `OPENTTD_PASSWORD` | (empty) | `network.server_password`; empty means anyone with the address can join |
| `OPENTTD_MAX_CLIENTS` | `25` | `network.max_clients`, 2-255; spectators count, the server itself does not |
| `OPENTTD_MAX_COMPANIES` | `15` | `network.max_companies`, 1-15 |
| `OPENTTD_PAUSE_WHEN_EMPTY` | `true` | `network.min_active_clients` 1 (pause while no client plays in a company) or 0 |
| `OPENTTD_PUBLIC` | `false` | `network.server_game_type` `public` (listed through OpenTTD's game coordinator, with an invite code) or `local` |
| `OPENTTD_BREAKDOWNS` | `reduced` | `difficulty.vehicle_breakdowns`: `none`, `reduced`, `normal`. Applied to the running map at every start |
| `OPENTTD_DISASTERS` | `false` | `difficulty.disasters`. Applied to the running map at every start |
| `OPENTTD_MAP_SIZE` | `256x256` | New maps only: 64, 128, 256, 512, 1024 or 2048, as `N` or `WxH` (`game_creation.map_x`/`map_y`) |
| `OPENTTD_CLIMATE` | `temperate` | New maps only: `temperate`, `arctic`, `tropic`, `toyland` |
| `OPENTTD_START_YEAR` | `1950` | New maps only: `game_creation.starting_year`, 1-5000000 |
| `OPENTTD_SEED` | (empty) | New maps only: 0-4294967295 (passed as `-G`); empty = random |
| `OPENTTD_INFLATION` | `false` | New maps only: `economy.inflation` (OpenTTD refuses to change it in a network game) |

Invalid values fall back to the default with a warning in the log. Computer players are always
off (`difficulty.max_no_competitors 0`; no AI scripts are installed). NewGRFs, game scripts and
content downloads are not offered.

Each setting was read back on the running server (console `setting <name>`, `getdate`,
`getseed`, `clients`, `companies`) or shown with headless clients (see Testing): name, password
(no password: the client waits at the password prompt; wrong: `Client 3 made an error and has been
disconnected: wrong password`; right: joins), max clients (a third client is refused with `server
full` at 2), max companies (a client asking for a new company is refused with `server full` once
the limit is reached; spectators still join), pause (`*** Game paused (number of players)`, the
date stayed at 1950-01-10 over a restart; with 0 the date of an empty server ran from 1990-03-02 to
03-13 in ~30 s), public (`Your server is now registered with the Game Coordinator ... Invite code:
+Tu5K5z6`), breakdowns and disasters (read back after the console set on new and loaded maps),
map size, climate, start year, seed and inflation (`map_x` 11, `arctic`, `Date: 1990-01-03`,
`Generation Seed: 12345`, inflation `true`).

Not offered: an rcon password (`network.rcon_password`). A client can only send rcon after it
has fully joined, and no client script runs at that point (`on_client.scr` runs at connect, where
the server ignored it), so it could not be shown to work. `rcon_password` and `admin_password` are
written empty at every start: nobody has the remote console, and the admin port (TCP 3977) does
not listen (OpenTTD opens it only with an admin password).

## Files and the config

| Path | What |
|------|------|
| `/game/openttd` | The install (replaced as a whole on an update); `.bipops-version` |
| `/game/openttd-config` | OpenTTD's personal dir: `openttd.cfg`, `private.cfg`, `secrets.cfg` (mode 600), `baseset/opengfx-<v>.tar`, and the folders OpenTTD makes. With `-c <dir>/openttd.cfg` OpenTTD uses that dir as its personal dir |
| `/game/openttd-data` | **backupdir**: `save/` (our stop saves `bipops-<UTC time>.sav`, newest 3 kept, and `autosave/`), `.world-version`, `broken/` |

`/game/openttd-config/save` is a symlink to `/game/openttd-data/save`.

OpenTTD writes all three config files back with its live values at exit. `start.sh` sets only the
keys above at every start with `ini-set.py` and leaves every other line as the server wrote it.
Values are line-safe: control characters (line breaks included) are dropped, so a value can never
add a key or a section, and a value that is not a plain word or number is written in double quotes
(OpenTTD strips one leading and one trailing quote, so `Test "quoted" name` arrives intact).

**First start gotcha:** OpenTTD reads `private.cfg` and `secrets.cfg` only when `openttd.cfg` has
`[version] ini_version` 1 or newer. A first start has no such file, so OpenTTD reads every setting
from `openttd.cfg` (as for a config from before the split), and the join password written to
`secrets.cfg` would be ignored. Until the server has written its configs once, `start.sh` writes
the private and secret keys into `openttd.cfg` as well; OpenTTD moves them to their own files at
exit (checked: the password left `openttd.cfg` and sits in `secrets.cfg`). Do not seed
`ini_version` yourself: lower versions run value migrations, and the right value is the build's own.

## Install and updates

`install.sh` runs as `bipops` before every start:

1. OpenGFX: reads the stable version from `https://cdn.openttd.org/opengfx-releases/latest.yaml`,
   the sha256 of `opengfx-<v>-all.zip` from that release's `manifest.yaml`, downloads, checks,
   unzips and keeps only the new `opengfx-<v>.tar` in `/game/openttd-config/baseset/`. Any failure
   keeps the installed set.
2. OpenTTD: `stable` reads `https://cdn.openttd.org/openttd-releases/latest.yaml`; a pinned version
   is used as is. The sha256 of `openttd-<v>-linux-generic-amd64.tar.xz` comes from
   `https://cdn.openttd.org/openttd-releases/<v>/manifest.yaml`. The download is checked, unpacked
   into `/game/.openttd-install.<pid>`, and the new binary's `-h` must print `OpenTTD <v>`. Only
   then is the old install renamed away and the new one moved to `/game/openttd`. Any failure
   (CDN down, unknown version, bad checksum) keeps the installed build.
3. **Never older than the world:** `start.sh` records the newest version that ran the map in
   `/game/openttd-data/.world-version` (part of the backup). install.sh refuses an older target,
   and start.sh refuses to launch an install older than the marker (after a restore or a manual
   change).

The YAML files are read with `awk`, not the image's `yq`: that `yq` (the Python jq wrapper) reads
`16.0` as a number, so a version like `15.10` would turn into `15.1`.

Players need the same version as the server. With `stable` the server moves to a new release at
its next start, and Steam updates players to the newest release on its own.

No library was missing on the image (`ldd` clean); the generic build ships its own `lib/`.

## Start, ready signal and player count

`start.sh` picks the newest save in `save/` and `save/autosave/` by mtime and checks it with
`openttd -q <save>` (reads the whole save; exit 1 for a cut or junk file: `Internal error: liblzma
returned error code`). A save that fails is moved to `broken/` and the next newest is tried. No
save: a new map is generated from the settings. The server runs as
`openttd -D 0.0.0.0:<port> -c /game/openttd-config/openttd.cfg [-g <save> | -G <seed>]`.

**Console.** OpenTTD reads console commands on stdin (a FIFO here) with `select()` and
`fgets()`. When two lines arrive in one read, the second stays in stdio's buffer until the next
write to stdin (`save x` followed at once by `quit` saved and never quit). So every command is
sent alone and followed by empty lines (a no-op, nothing printed) until its reply shows up. A
command sent before the console is up gets `Command 'server_info' not found.`; one sent while a map
is generated is answered after the map is done.

**Ready.** `Listening on 0.0.0.0:3979 (IPv4)` comes *before* the map is generated (18 s before it
on a 4096x4096 map), so it is not the ready line. The manager in `start.sh` sends `server_info`
until it gets an answer (only after the map is generated or loaded), applies the breakdowns and
disasters settings, saves a new map once, and prints
`[bipops] OpenTTD server ready: map loaded, players can join on port <port>`. Clients joined right
after it.

**Players.** Every 30 s the manager sends `server_info`; the output filter hides the reply and
prints `[bipops] Players online: N` from `Current/maximum clients: N/ M` (on change and every
10 minutes), which svc-metrics reads (`logregex.count_pattern`, anchored). Shown with headless
clients: 1 with one client, 2 with two, back to 0 after they left. OpenTTD prefixes every line
with player text (chat `[All] name: ...`, `*** name has joined the game (Client #n)`) with U+200E,
so a chat line or a name can never start a line with `[bipops]`. The join/leave lines are not used.

## Stop and saves

OpenTTD exits on SIGTERM **without saving** (`autosave_on_exit` is off; the save dir stayed
empty). The server runs with TERM and INT blocked, and the `start.sh` trap sends
`save bipops-<time>`, waits for `Map successfully saved to '...'`, then sends `quit`. With
`threaded_saves` the message comes before the file is written (the file was still growing), but
`quit` waits for the save thread, so the server exits when the save is complete.

Measured (`docker stop -t 30`, 15 MB/s test write cap, `S6_KILL_GRACETIME=20000`):

| Map | Save size | Game exited | Whole stop with backup |
|-----|-----------|-------------|------------------------|
| 256x256 | 0.09 MB | 3.3 s | 3.5 s |
| 2048x2048 | 6.7 MB | 4.8 s | 5.0 s |

4096x4096 is not offered: its lzma save took 11-15 s (24 MB) and an empty map already used
286 MB, which leaves too little of the 30 s stop for a grown map on a slower CPU.

The stop save matched the snapshot taken right after it (md5). The next start loaded it with the
same date, company and seed. Autosaves: every 5 minutes of real time while the game runs
(`gui.autosave_interval`), 6 kept (`max_num_autosaves`, rotating `autosave0..5.sav`). A paused
game does not autosave, and nothing changes while it is paused. Seen over a 36-minute run with
pause off: `autosave0` at 02:09:30, then one every ~5 minutes up to `autosave5`, then `autosave0`
and `autosave1` were rewritten (never more than 6).

**Crash:** a `kill -9` of the server makes `start.sh` exit (`OpenTTD exited on its own (code
137)`) and the container runs its stop backup; the play since the last save is lost (at most the
5-minute autosave interval). The next start loads the newest save `-q` accepts: with the newest
save cut to 300 KB it logged `WARNING: prerestore.sav cannot be read (Internal error: liblzma
returned error code); moving it to /game/openttd-data/broken.` and loaded `autosave0.sav`.

**Restore:** a restore replaces the whole `save/` dir (rsync `--delete`), so the restored
snapshot's newest save wins over newer local saves. Tested through the API
(`POST /api/backups`, then `POST /api/backups/latest.0/restore`) on a running 2048x2048 map:
snapshot at game date 1993-02-27, live date 1993-07-22 with a newer autosave and the stop save of
the restore itself; after the restore (5 s to ready) the server loaded the snapshot's
`prerestore.sav` at 1993-03-03, and the newer local saves were gone.

## Ports

| Port | Protocol | Use |
|------|----------|-----|
| `OPENTTD_PORT` (3979) | TCP | Game |
| `OPENTTD_PORT` (3979) | UDP | LAN discovery and server info queries |

Joining by address works with a different outside port (tested 13979 outside, 3979 inside).
Two servers ran on one host at the same time (13979 to 3979, and 24242 mirrored) and each took its
own client. The
bipops-ui config mirrors the port anyway, so the port the server registers with the game
coordinator (public listing) is the one players reach. From the test host (no port forward) the
coordinator registered the server as `Behind NAT` and gave an invite code; players then go through
OpenTTD's STUN/TURN relay. A join through the public list or an invite code was not tested
(a headless client did not join through the invite code in 40 s).

## Memory and CPU

| Map | RSS after start | Notes |
|-----|-----------------|-------|
| 256x256 | 31-33 MB | |
| 2048x2048 | 147-163 MB | 4 s to generate, date running |
| 4096x4096 | 286 MB | 18 s to generate (not offered) |

An empty server uses well under 1% of a vCPU and ran 36 minutes (2048x2048, pause off) with one
pid, no restart and RSS steady at ~104 MB after a reload. OpenTTD simulates on one thread.

A clean first install from an empty volume (OpenGFX + OpenTTD download, check and swap, map,
ready) worked three times in a row, ready 67-107 s after `docker run` (most of it the image's
SteamCMD self-update).

## Testing

A second OpenTTD in a test container joins as a headless client:

```sh
openttd -v null:ticks=2000000000 -s null -m null -n <host>:<port>[#255] -p <password> -c <dir>/openttd.cfg
```

`ticks` must be large: the null driver runs ticks as fast as it can and the client quits when they
run out (1000 ticks ended before the join). `#255` joins as a spectator. It stays connected (it
logs `Missed frame for sync-test` warnings) until killed; the server then logs `*** <name> has
left the game (connection lost)`. Give it its own config dir with `[version] ini_version = 8` and
a `private.cfg` `client_name`.

## Docker run

```sh
docker run -d --name openttd \
  -p 3979:3979/tcp -p 3979:3979/udp \
  -v openttd-game:/game -v openttd-backups:/backups \
  -e BIPOPS_GAMESERVER=openttd \
  -e OPENTTD_SERVER_NAME="My OpenTTD Server" \
  -e OPENTTD_PASSWORD=secret \
  -e S6_KILL_GRACETIME=20000 \
  justmiles/bipops
```
