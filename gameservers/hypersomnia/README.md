# Hypersomnia

Dedicated server for [Hypersomnia](https://hypersomnia.io/), a free and open source top-down
competitive shooter (bomb defusal and gun game, with bots). It runs the project's own headless
Linux server (`Hypersomnia-Headless.AppImage`, native x86_64, no X). Hypersomnia is free on Steam
(app 2660970) and from hypersomnia.io for Windows, Linux and macOS. `install.sh` downloads the
server from https://hypersomnia.io/builds/latest/ at each start, so no game files are part of the
image. Tested 2026-12-31 on version 4.5.0 (commit 6388105).

No account is needed to download, to run the server, or to join it: a player's game makes its own
key (a `key_...` account, "self-signed") and joins by address.

## Licences

Checked in the repository (https://github.com/TeamHypersomnia/Hypersomnia, `master`) and in the
4.5.0 headless AppImage and client AppImage:

| Files | Found | What the server holds |
|-------|-------|-----------------------|
| Code | AGPL-3.0 (`LICENSE.md`) | the unmodified server binary |
| Everything under `content/` (maps, art, sounds, fonts' use) | CC0 (`hypersomnia/content/README.md`): "All Hypersomnia game assets (i.e. *everything* under `content/`) are CC0", sound effects picked from CC0 freesound.org uploads | kept (the server needs the arenas) |
| `content/gfx/necessary/social/*` (sign-in buttons) | brand logos (Steam, Discord...), the exception in that README | in the client and the AppImage; not shown by the server |
| `content/gfx/necessary/editor_*.png` | some from or inspired by game-icons.net (CC BY 3.0) | editor only |
| Tutorial music | "Calm Ambient 2 (Synthwave 15k)", OpenGameArt, CC0 | client only |
| `content/fonts/Ubuntu-Regular.ttf` | Ubuntu Font Licence 1.0 (commercial use allowed) | in the AppImage |
| `detail/hrtf/*.mhr` | SADIE II database, Apache-2.0 (`detail/hrtf/README.md`) | in the AppImage (client audio) |
| `usr/lib/libc++*`, `libunwind` | LLVM, Apache-2.0 with LLVM exception | in the AppImage |

The release's `content/` file list is identical to the repository's (2,420 files). The official
arenas are the three in the repository and the release: `de_cyberaqua`, `de_silo`, `fy_minilab`.
No file in the server or the client has non-commercial terms.

Community maps (hypersomnia.io/arenas) have their own authors and terms. The server never
downloads them: the map cycle takes only the official arenas, and the community map source
(`external_arena_files_provider`) is empty.

**AGPL as a host.** The AGPL's extra duty (section 13: offer the source to the users of a
modified program over a network) applies only to a modified program. BipOps runs the project's
own signed build unmodified, downloaded by the server from the project's site, so there is no
source to offer beyond the project's own (players can get it on GitHub). If the server is ever
patched, the patched source must be offered to its players.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `HYPERSOMNIA_PORT` | `8412` | Game port, UDP (`server_start.port`) |
| `HYPERSOMNIA_SERVER_NAME` | `BipOps Hypersomnia Server` | `server.server_name` (up to 60 characters, one line) |
| `HYPERSOMNIA_PASSWORD` | (empty) | `server_private.server_password` (up to 64 characters). Empty: anyone with the address joins. Admins need none |
| `HYPERSOMNIA_SLOTS` | `16` | `server_start.slots`, players at once, 1-58. Bots take no slot; admins get a kept place on a full server |
| `HYPERSOMNIA_MAP_CYCLE` | `de_cyberaqua,de_silo,fy_minilab` | The maps that follow each other, comma-separated, only official arenas (`de_cyberaqua`, `de_silo`, `fy_minilab`), each optionally followed by a game mode (`bomb_defusal`, `gun_game`). Others are left out with a warning; one map alone stays |
| `HYPERSOMNIA_MAP` | (empty) | Start map, one of the cycle's. Empty: the cycle chooses. After a restart the server goes on from the map it was on |
| `HYPERSOMNIA_MAP_CYCLE_RANDOM` | `true` | `false`: the cycle in its order |
| `HYPERSOMNIA_BOT_QUOTA` | (empty) | Empty: the map's own bots (with the Progressive difficulty they level up with the players). `0`: no bots. `N` (up to 20): teams filled up to N players in all, split between the teams and rounded up (3 gives 2 a side), humans taking bots' places; only with a fixed difficulty (Progressive takes its count from the map) |
| `HYPERSOMNIA_BOT_DIFFICULTY` | `PROGRESSIVE` | `VERY_EASY`, `EASY`, `MEDIUM`, `HARD` or `PROGRESSIVE`. Not offered in the catalog: only the Progressive/fixed switch was shown to change anything (the bot count above) |
| `HYPERSOMNIA_FRIENDLY_FIRE` | `false` | `true`: teammates hurt each other. Not offered in the catalog: no effect could be shown without a real match |
| `HYPERSOMNIA_GAME_SPEED` | `0.75` | The whole game's speed, 0.5-1.5 (1 is the original Hypersomnia). |
| `HYPERSOMNIA_ADMINS` | (empty) | Admin account ids, comma-separated (`steam_7656...`, `0x...` or `key_...`; in the game: Settings, Account, Copy account id). Always limited rights (`RCON`, see Admins) |

The values are written as JSON with Python's encoder (`hypersomnia-config.py`) into
`conf.d/bipops.json` and `conf.d/private.json` (password and admins, mode 600), so no value can
add or change another setting. The game is started with no `HYPERSOMNIA_*` variable in its
environment (it reads its own variables of those names), so only these files configure it.

Fixed by BipOps, not settings: off the public server list (`notified_server_list` empty), no
browser players (`allow_webrtc_clients` false), no community maps, no daily self-update and no
updater (`self_update` points nowhere), no Discord, Telegram, ranked-report or tournament
webhooks, one casual instance.

## Settings and the administration panel

The game keeps what changed while it ran in `runtime_prefs.json` and, on the next start, that
file wins over `conf.d` (it holds every effective `server` value that differs from the defaults,
not only panel changes: the server name it ran with, the map it was on). `hypersomnia-config.py`
cuts the file down at every start:

- Kept: what a limited admin can change (the map, the game mode, the map cycle and its order),
  unless the matching BipOps setting changed since the last start: then the site's value wins.
  So the latest change wins: an admin's map cycle stays over restarts until the map cycle is
  changed on the site, and an admin's current map stays until the start map is changed.
- Dropped: everything else (only the site sets it) and any map that is not an official arena.

The settings applied at the last start are kept in `user/.bipops-applied.json`.

## Admins

An admin is an account id, never a password. Every admin, whatever their rights, gets in without
the password and into a full server (a place kept for admins).

| Level | Can | Offered |
|-------|-----|---------|
| `RCON` | kick, ban, the arena, the game mode, the map cycle; restart or shut down the server | yes (all admins) |
| `MASTER_RCON` | everything in the panel: every `server` variable, including the server list address, the community map download URL, the update settings and webhook picture links | no |

A full admin could point the server at any host (the server list, the map download source), so
it could make the server send requests anywhere and change what it downloads. Limited admins
cannot change those. An admin's Restart or Shutdown makes the server exit: `start.sh` starts it
again within 2 s. "Check for updates now" reaches nothing (the updater points to 127.0.0.1).

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| `8412` | UDP | Game (`HYPERSOMNIA_PORT`). The external port may differ: joining by address works through a mapped port (tested 41412 to 8412) |

Two servers on one host do not clash: each container has its own network, and the host ports
differ.

**Public server list: not offered.** The list registers the address the masterserver sees the
heartbeats come from. Behind Docker's NAT the source port stays the internal one (a test server
was told by the masterserver that it was `<public ip>:8412`, its internal port), so with a different external port the list
would advertise a port nobody can reach. Players join by address.

**Browser players: off.** They connect over WebRTC, set up through the masterserver, which needs
the server on the public list (the project's guide: "not on the server list - browser players
can't join"), and a second UDP port (9000) whose candidates would carry the internal port. Players
need the free game (Steam or hypersomnia.io).

**What the server contacts:** nothing on its own. The game port only answers players. Only
`install.sh` reaches hypersomnia.io at each start (the version file, the AppImage and its
signature). Players' games check their own accounts with hypersomnia.io; the server checks their
certificates offline against the identity broker's key.

## Data

| Path | Content | Backed up |
|------|---------|-----------|
| `/game/hypersomnia` | the unpacked server, replaced as a whole on an update | no |
| `/game/hypersomnia-data/user/.keys/server.key` | the server's identity key, made on the first start. Players' favorites know the server by it; a new key makes it a new server to them | yes |
| `/game/hypersomnia-data/user/runtime_prefs.json` | the panel's map, mode and map cycle (see above) | yes |
| `/game/hypersomnia-data/user/server_bans.json` | bans | yes |
| `/game/hypersomnia-data/user/conf.d/` | settings, rewritten at each start (`private.json` holds the password) | no |
| `/game/hypersomnia-data/logs/`, `cache/` | the game's logs and caches | no |

A match lives only in the server's memory: a stop or restart ends the round being played. The
server writes `runtime_prefs.json` on SIGTERM ("Gracefully shutting down", "Writing server_vars to
disk") and exits in about 0.3 s; a whole stop with the backup took 0.8 s.

## Updates

At every start `install.sh` reads `version-Headless-AppImage.txt` and installs a newer build
(signature checked with `ssh-keygen -Y verify` against the project's key, version checked with
`--version-line`, never older than the installed one). A failed download or check keeps the
installed version; a cut download is resumed at the next start.

Players' games update themselves (Steam does it on launch), and a server of another version
refuses them. A long-running server is not updated under its players: when a new version comes
out, players on the new version cannot join until the server is restarted (a restart from the
site updates it in about a minute). The game's own daily update (`HYPERSOMNIA_DAILY_UPDATE`) is
off: it would restart the server under its players and replace the files without our check.

## Ready and player count

`start.sh` asks the server for its heartbeat over the game port (`hypersomnia-info.py`, the
request the game sends to a favorite server; the reply is signed with the server's key and must
carry our random sequence). Once it answers: `[bipops] Hypersomnia server ready: players can join
on UDP port 8412`. Every 30 s: `[bipops] Players online: N` with N the server's count of humans
online (players and spectators, admins included; bots never). Server output starting with
`[bipops` is indented, so no game line can fake either.

## Resource use (4.5.0, measured)

Whole container (s6, svc-metrics and the game), docker stats:

- Empty server with its map's bots (6 on de_cyberaqua, Progressive): 50-74 MiB, 5-16% of one core
  over 33 minutes.
- 20 bots (HARD) and 4 clients on de_cyberaqua: ~73 MiB, ~34% of one core, ~207 kbps out in all
  (~52 kbps per client). Traffic follows the characters being driven (bots included), not the map.
- Disk: 64 MB installed; the first install also needs the 37 MB AppImage next to it for a moment.

The smallest Fargate shape (1 vCPU, 2 GB) carries a full server with room to spare.

## Tested (2026-12-31, JUST-372)

On a local build of this definition (image `bender-372/bipops:build`), with
`--device-write-bps` 15 MB/s and the game port mapped to another outside port (41412 to 8412):

- Three clean first installs from an empty volume: ready after 63, 64 and 67 s (download, signature
  check, unpack, boot). A second start on the same volume skips the download.
- The real client (4.5.0, headless under Xvfb) joined by address through the mapped port with no
  account (a self-signed `key_` identity). Password: refused without it ("Wrong password. Try
  again."), joined with it. Slots 2: the third player was refused ("The server is full."). An
  admin (`key_` id in `HYPERSOMNIA_ADMINS`) joined the full, passworded server without the
  password. The count followed the joins (0, 1, 2, 3, 4) while 4-20 bots played.
- Settings seen on the running server: name and slots (log and heartbeat), password required
  (heartbeat flag), start map and map cycle (log, heartbeat arena), game speed 1.25 (heartbeat
  `speed_hundredths` 125), bots off (0 online), a bot count of 6 with a fixed difficulty (3 a side).
- Stop: the game logs "Gracefully shutting down", writes `runtime_prefs.json` and exits in
  0.2-0.35 s; the whole stop with the backup took 0.45-0.8 s. A second start kept the server key
  and the settings.
- Backup and restore through the management API: after deleting `server.key` and overwriting
  `runtime_prefs.json`, the restore brought both back and the server relaunched with the same key.
- An empty server ran 33 minutes without exiting.
- `make verify GAMESERVER=hypersomnia VERIFY_ARGS="--port 8412"` passed.
- With the list off the game opened no outside connection; the only outside traffic was
  install.sh's download from hypersomnia.io.

## Docker run example

```sh
docker run -d --name hypersomnia \
  -e BIPOPS_GAMESERVER=hypersomnia \
  -e HYPERSOMNIA_PORT=8412 \
  -e HYPERSOMNIA_SERVER_NAME="My Hypersomnia Server" \
  -e HYPERSOMNIA_PASSWORD=secret \
  -e HYPERSOMNIA_ADMINS=steam_76561198000000000 \
  -p 8412:8412/udp \
  -v hypersomnia-game:/game \
  justmiles/bipops:latest
```
