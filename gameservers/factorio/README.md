# Factorio

Dedicated server for [Factorio](https://factorio.com/), the factory-building game. It is Wube
Software's free **headless** Linux server (native x64, ~65 MB download, 300 MB unpacked), which is
not on Steam's anonymous servers. `install.sh` downloads it from factorio.com at every start; the
game files are never part of the image. Tested 2026-12-30 on 2.1.28 (build 88205), the stable and
newest version that day.

No account or token of ours is needed: the download needs no login, and with player verification
on the server fetches its "padlock" from `auth.factorio.com` anonymously
(`Obtained serverPadlock ... from the auth server`). Players join by address. The server is never
listed in the public server list, because listing needs a factorio.com user name and token.

**Licence.** Factorio's terms (`data/eula.txt` in the download, same text as
https://factorio.com/terms-of-service, last updated 10 October 2024) say: "You may use the free
Factorio headless server to run and operate a commercial service providing servers to players.
However we reserve the right to request the cessation of the service should an issue with the
service provider arise." They also forbid distributing the game or its parts, so each server
downloads it itself.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `FACTORIO_PORT` | `34197` | UDP game port |
| `FACTORIO_VERSION` | `stable` | `stable` follows the stable channel (`https://factorio.com/api/latest-releases`, updated at each start), or a version such as `2.1.27` |
| `FACTORIO_SERVER_NAME` | `BipOps Factorio Server` | `name` in `server-settings.json` (control characters dropped) |
| `FACTORIO_DESCRIPTION` | (empty) | `description` |
| `FACTORIO_PASSWORD` | (empty) | `game_password`; empty means anyone with the address can join |
| `FACTORIO_MAX_PLAYERS` | `0` | `max_players`, 0 = unlimited (admins can join a full server) |
| `FACTORIO_VERIFY_USERS` | `true` | `require_user_verification`: only players with a valid factorio.com account |
| `FACTORIO_ADMINS` | (empty) | Comma-separated factorio.com user names written to `server-adminlist.json`; nobody is admin by default |
| `FACTORIO_ALLOW_COMMANDS` | `admins-only` | `allow_commands`: `admins-only`, `true` or `false` (Lua console commands; using one turns off achievements for the world) |
| `FACTORIO_AUTOSAVE_INTERVAL` | `10` | `autosave_interval`, minutes of game time, 1-1440 |
| `FACTORIO_AUTOSAVE_SLOTS` | `5` | `autosave_slots`, 1-100 |
| `FACTORIO_AFK_KICK` | `0` | `afk_autokick_interval`, minutes, 0 = never |
| `FACTORIO_AUTO_PAUSE` | `true` | `auto_pause`: pause the game while nobody is on |
| `FACTORIO_SPACE_AGE` | `false` | Turn on the expansion mods (`space-age`, `quality`, `elevated-rails`, `recycler`) |
| `FACTORIO_MAP_PRESET` | `default` | New worlds only: `default`, `rich-resources`, `marathon`, `death-world`, `death-world-marathon`, `rail-world`, `ribbon-world`, `lakes`, `island` |
| `FACTORIO_MAP_SEED` | (empty) | New worlds only: a number from 0 to 4294967295 (empty = random) |

`start.sh` writes `server-settings.json` at every start with `jq` from the shipped
`data/server-settings.example.json` (comments removed), with `visibility` public and LAN off and
no user name, password or token. Invalid numbers fall back to the default.

Checked on the running server over RCON `/config get <name>`, which reads the live values: name,
description, password (`The server currently has a password.`), max players, user verification,
Lua commands, autosave interval, AFK kick and both visibilities. Seed with `/seed`. Autosave slots:
with interval 1 and 2 slots the server wrote `_autosave1`, `_autosave2`, then `_autosave1` again.
Preset: `death-world` gave the world's `enemy-base` autoplace frequency 2 and size 2 (default 1),
read with `/sc` on a throwaway world. Pause: an empty server with the default `auto_pause` stayed
at tick 23 after a minute, and advanced ~60 ticks a second with `FACTORIO_AUTO_PAUSE=false`.
Admins: the server loads the file (names lowercased), and `/promote` / `/demote` / `/ban` over RCON
write back to `server-adminlist.json` / `server-banlist.json`. `/admins` lists only admins who
have joined, so it shows nothing on an empty server. The admin list is rewritten from
`FACTORIO_ADMINS` at every start, so an in-game `/promote` lasts until the next restart; bans stay.

Not offered: public listing (needs the customer's factorio.com user name and token; it could not
be tested without an account), the whitelist (cannot be shown to take effect without a client),
and other mods.

## Install and updates

`install.sh` runs as `bipops` before every start:

1. `stable`: reads `.stable.headless` from `https://factorio.com/api/latest-releases`. A pinned
   `X.Y.Z` is used as is. If factorio.com cannot be reached, the installed build is kept.
2. Looks the archive up in `https://factorio.com/download/sha256sums/`
   (`factorio-headless_linux_<v>.tar.xz`, or `factorio_headless_x64_<v>.tar.xz` for 1.x). No
   checksum (unknown version, site down): keep the installed build.
3. Downloads `https://factorio.com/get-download/<v>/headless/linux64` (a redirect to
   `dl.factorio.com`), checks the sha256, unpacks into `/game/.factorio-install.<pid>`, and runs the
   new binary's `--version`. Only then does it rename the old install away and the new one into
   `/game/factorio`. Any failure keeps the old install untouched.
4. **Never older than the world:** `start.sh` records the newest version that ran the world in
   `/game/factorio-data/.world-version` (part of the backup). A target older than that is refused
   (`Refusing Factorio 2.1.27: the world was last run by 2.1.28 ...`) and the installed build is
   kept; `start.sh` also refuses to launch an install older than the marker (after a manual
   change). Factorio itself cannot load a save from a newer version.

Tested: pinned 2.1.27 on an empty volume, then `stable` upgraded it to 2.1.28 and loaded the
2.1.27 world (`Map version 2.1.27-0`); pinning 2.1.27 again was refused; `9.9.9` (no checksum) and
a start with no network (`--network none`) kept 2.1.28. The install takes ~8 s; a first start is
ready in about a minute (most of it is the image's SteamCMD self-update).

**Version mismatch:** clients and server must run the same version. Steam updates clients on the
stable branch by itself, so with `stable` a restart brings the server level. A client newer than
stable is on an experimental branch (Steam: Properties > Betas > None). A server pinned to an older
version needs the same version in Steam's Betas list, or `stable`.

## Space Age expansion

The headless build ships the expansion mods and turns them **all on** by default; a player without
the expansion cannot join such a server. `start.sh` writes `mods/mod-list.json` with only `base`
on unless `FACTORIO_SPACE_AGE=true`. No account is needed either way: with it on, the server loads
`space-age`, `quality`, `elevated-rails` and `recycler` and the world has nauvis, vulcanus,
gleba, fulgora and aquilo. (All four are `expansion_required`; `recycler` is the split-out part
that Quality and Space Age depend on.)

Loading an expansion world with the expansion off does not fail: Factorio migrates it and the next
save drops the expansion content. So `/game/factorio-data/.expansion` records whether the world
has had it on, and once on it stays on (`WARNING: This world was played with the Space Age
expansion ...`). Turning it on for an existing base world converts the world (logged).

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 34197 | UDP | Game (`FACTORIO_PORT`) |
| 27015 | TCP | RCON, bound to 127.0.0.1 only, random password per launch |

The server is not listed, so nothing advertises a port: the outside port can differ from the
inside one. Tested with two servers at once, outside UDP 41297 and 41298 both mapped to 34197:
each answered a connection request packet on its own outside port, with its own world.

## Files

| Path | Contents |
|------|----------|
| `/game/factorio` | The install (replaced as a whole on update) |
| `/game/factorio-write` | Factorio's write-data: `config.ini`, `mods/mod-list.json`, `server-settings.json` (mode 600), `factorio-current.log` |
| `/game/factorio-data` | **backupdir**: `saves/` (world + autosaves), `server-adminlist.json`, `server-banlist.json`, `.world-version`, `.expansion` |

`write-data/saves` is a symlink to `/game/factorio-data/saves`, so autosaves land in the backup.
The server starts with `--start-server-load-latest`, which loads the newest save there (the stop
save or a newer autosave). A new world is created first with `--create saves/world.zip` and the
seed/preset.

## Stop

Factorio saves the loaded save on SIGTERM and exits (`Received SIGTERM, shutting down`,
`Saving map as /game/factorio-data/saves/world.zip`, `Goodbye`). `start.sh` execs the server, so
it gets the stop TERM directly. Measured with `docker stop -t 30` on the test image:

- New world (~0.6-0.8 MB save): game gone in 0.4-2.0 s, whole stop with the backup 0.6-2.2 s. The
  stop backup's `world.zip` had the same md5 as the live one.
- Test megabase (43,000 chunks, 1.14 million working assemblers, 542 MB save): the save took ~9 s,
  the game exited after 10.3 s, the backup 1 s, 11.3 s in total. The catalog sets
  `S6_KILL_GRACETIME=20000`, leaving ~6 s for the backup inside the 30 s kill timeout.

Factorio writes a save as `<name>.tmp.zip` and renames it when complete. A KILL in the middle of a
save (tested: KILL 3 s into the 542 MB save) left the previous `world.zip` whole next to a partial
`world.tmp.zip`; load-latest skipped the partial file and loaded the intact world, and
`start.sh` deletes leftover `*.tmp.zip` files. So a factory too big to save within the grace loses
the play since its last save (autosave interval), never the world. The factoriotools image
suggests 120 s for very large saves on slow disks; a save larger than ~1 GB on a slow disk is the
case that would hit the grace here.

## Players and readiness

`metrics` is `strategy: none` with a ready line: no player count is reported until a real client
has joined, so idle shutoff never stops this server. RCON `/players online count` answers
`Online players (0):` on an empty server and does not turn off achievements (unlike `/c` and
`/sc`). The RCON block in `.bip-ops.yaml` is ready; switch to `strategy: rcon` once a real join
shows `Online players (1):`.

Ready line: `changing state from(CreatingGame) to(InGame)`, printed after the world is loaded, the
UDP socket is bound and the padlock came from the auth server. The game port answers connection
requests from then on.

With `FACTORIO_VERIFY_USERS=true` the server needs `auth.factorio.com` at start: unreachable, it
exits (`MultiplayerManager failed: Failed to reach auth server`).

## Secrets in the log

Factorio prints its command line with the RCON password replaced by `<private>`, and never logs
the join password (checked with a test password). The launch still goes through
`run-masked.sh FACTORIO_PASSWORD FACTORIO_RCON_PASSWORD`. `server-settings.json` (with the join
password) is mode 600.

## Resources

Measured on the test host (Xeon Gold 6254): an empty new world ~200 MiB for the container, ~0.4%
of a vCPU for the server while paused, over 30+ minutes without an exit. The 542 MB test megabase
used 3.4-4.3 GiB and just over one core. Factorio's game update runs on one main thread, so
single-core speed decides how large a factory keeps 60 UPS; a second core keeps saving and map
transfers to joining players off it.

## Docker run example

```sh
docker run -d --name factorio \
  -e BIPOPS_GAMESERVER=factorio \
  -e FACTORIO_SERVER_NAME="My Factory" \
  -e FACTORIO_PASSWORD=secret \
  -e FACTORIO_ADMINS=myname \
  -p 34197:34197/udp \
  -v factorio-game:/game \
  justmiles/bipops:latest
```
