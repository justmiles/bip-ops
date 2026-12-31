# OpenRCT2

Multiplayer server for [OpenRCT2](https://openrct2.io/), the open-source re-implementation of
RollerCoaster Tycoon 2: friends build and run one park together. It runs the project's own
**Linux build for Ubuntu Noble** from its GitHub releases (native x64, ~93 MB download, 51 MB
after `install.sh` cuts it down), headless. The game files are never part of the image. Tested
2026-12-31 on OpenRCT2 0.5.8 (released 2026-12-06, the newest release, network version `0.5.8-0`).

**Players need the original RollerCoaster Tycoon 2** (Steam or GOG) **plus the free OpenRCT2
client**, the same version as the server. The server uses **no original game files**: headless
OpenRCT2 skips the check for them and never loads object images. A park was hosted, played for
30 minutes, saved, reloaded and joined without them (see Testing).

No account is needed to download the server, to run it, or to join it: players connect by
address. Each player's client makes a key pair on its first start; the server remembers players
by key hash (`users.json`).

## Licences

| Part | Licence | Source |
|------|---------|--------|
| OpenRCT2 (`openrct2-cli`, `libopenrct2.so`, `data/language`, `data/scenario_patches`) | GPL-3.0 | `doc/licence.txt` in the download |
| Objects (`data/object`, from [OpenRCT2/objects](https://github.com/OpenRCT2/objects) v1.8.1) | CC BY 4.0 | the repository's `LICENCE` |
| Title sequence parks ([OpenRCT2/title-sequences](https://github.com/OpenRCT2/title-sequences) v0.5.6) | CC BY 4.0 | the repository's `LICENSE` |
| Sound effects ([OpenSoundEffects](https://github.com/OpenRCT2/OpenSoundEffects)) | MIT code, CC BY 4.0 sounds | its README; **not kept** |
| Music ([OpenMusic](https://github.com/OpenRCT2/OpenMusic)) | CC BY-SA 4.0 (some tunes public domain) | its README; **not kept** |

No part of the release is under a non-commercial licence. What the server keeps is listed in
**Install and updates**. The `.parkobj` objects of the release carry small preview images credited
to the original games' artists ("Chris Sawyer; Simon Foster"); a headless server never loads
them, so `strip-objects.py` removes all image data and keeps each object's JSON only. The `.json`
objects only point at images inside a player's own RollerCoaster Tycoon 2 install.

Attribution for the starting park: the empty park is made from the object selection of "Grand
Valley Amusement Park" by Ruminator (OpenRCT2 title sequence, CC BY 4.0); none of its map, rides
or scenery is kept. The credits ship as `data/bipops/title-sequence-credits.txt`.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `OPENRCT2_PORT` | `11753` | Game port, TCP |
| `OPENRCT2_VERSION` | `latest` | `latest` follows GitHub's latest release (checked at each start), or a release such as `0.5.8` |
| `OPENRCT2_SERVER_NAME` | `BipOps OpenRCT2 Server` | `network.server_name`, 100 bytes, control characters dropped |
| `OPENRCT2_DESCRIPTION` | (empty) | `network.server_description`, 500 bytes |
| `OPENRCT2_GREETING` | (empty) | `network.server_greeting`, shown to players when they join, 500 bytes |
| `OPENRCT2_PASSWORD` | (empty) | `network.default_password`; empty = anyone with the address can join |
| `OPENRCT2_MAX_PLAYERS` | `16` | `network.maxplayers`, 1-64; the server itself does not count |
| `OPENRCT2_AUTOSAVE_MINUTES` | `5` | `general.autosave`: 1, 5, 15, 30 or 60 minutes; 10 autosaves are kept |
| `OPENRCT2_ADMIN_PASSWORD` | (empty) | A player who types `!admin <password>` in chat joins the Admin group (see Rights) |
| `OPENRCT2_DEFAULT_GROUP` | `user` | Group of a new player: `user` (build, demolish, run the park) or `spectator` (chat only) |
| `OPENRCT2_PARK_URL` | (empty) | First start only: https link to a `.park`, `.sv6`, `.sc6`, `.sv4` or `.sc4` file to play instead of the empty park |

Invalid values fall back to the default (with a warning for the autosave interval). Values are
written into `config.ini` quoted and escaped the way OpenRCT2 writes them (`\` and `"`), with
control characters dropped, so no value can add a setting. The join password is never on the
command line or in the log (checked: no match for it or the admin password in `docker logs`).

Not offered: public listing (`advertise` is always false: the server would need its outside
address and port registered with OpenRCT2's master server, which is not wired up), pausing while
empty (the save on stop runs on a game tick, see Stop and saves), `known_keys_only`, chat logs,
and players' own plugins.

## Files

`/game/openrct2` is the install (replaced as a whole on an update). `/game/openrct2-data` is
OpenRCT2's user data dir (`--user-data-path`) and the backupdir:

| Path | What |
|------|------|
| `save/bipops-park.park` | the park, written by our plugin on every stop (and once right after a new park starts) |
| `save/autosave/autosave_*.park` | the game's autosaves |
| `users.json`, `groups.json`, `keys/` | players by key hash with their groups, the groups, the server's key |
| `.park-version` | newest OpenRCT2 version that ran the park |
| `start/` | the downloaded starting park, if `OPENRCT2_PARK_URL` was used |
| `upgrade-backups/<version>/` | copies of the saves made before an update to a new version (newest 3 kept) |
| `config.ini` | rewritten at every start; holds the join password (mode 600); not backed up |
| `plugin/bipops-server.js` | our plugin, copied at every start; holds the admin password (mode 600); not backed up |

Caches OpenRCT2 rebuilds (`*.idx`) and its crash, desync, replay, chat and server log dirs are
also kept out of the snapshots.

## Install and updates

`install.sh` runs at every start (update-game) as `bipops`:

1. Reads the release from the GitHub API (`releases/latest`, or `releases/tags/v<version>`).
2. Downloads `OpenRCT2-v<version>-Linux-noble-x86_64.tar.gz`, which must match both GitHub's
   asset `digest` and the line in the release's `OpenRCT2-v<version>-sha256sums.txt`.
3. Unpacks next to the old install and cuts it down to the server's files: keeps
   `openrct2-cli`, `libopenrct2.so`, `doc/`, `data/language`, `data/object` (image data removed),
   `data/scenario_patches`; drops the GUI binary, `g2.dat`, `tracks.dat`, fonts, palettes,
   shaders, sound and music asset packs and the title sequences. One title park,
   "Grand Valley Amusement Park by Ruminator.park", is kept as `data/bipops/source.park`.
4. Checks that `openrct2-cli --version` reports the expected version, then swaps the directories.

If GitHub cannot be reached, or any check fails, the installed build is kept. A park never goes to
an older version: an older target than `.park-version` is refused. Before a newer version opens
the park, the saves are copied to `upgrade-backups/<old version>/`.

**Versions.** Client and server must have the same network version (`0.5.8-0` for 0.5.8). A
player on another version is refused at once with "bad version" (the server sends its version,
which the client shows). With `latest` the server moves to a new release at its next start;
players update OpenRCT2 from openrct2.org (it also offers the update in game).

## Starting park

OpenRCT2 makes new parks only in its graphical scenario editor, and the original games' scenarios
are not ours to ship. On a first start (no save yet):

- **`OPENRCT2_PARK_URL` set:** `park-url.py` accepts only `https://` links with no user info that
  end in a park or scenario file, resolves the host, and refuses it unless **every** address is
  public (no private, loopback, link-local, CGNAT, multicast or reserved range; tested on
  127.0.0.1, 10.x, 169.254.169.254, localhost and a tailnet name). curl then connects only to that
  checked address (`--resolve`), follows no redirects, and stops at 64 MB or 120 s. The file must
  pass `openrct2-cli parkinfo`. Any failure stops the start with the reason in the log.
- **Otherwise:** `plugin/bipops-newpark.js` runs once in single player (`openrct2-cli <park>
  --headless`) from a throwaway user dir on `source.park`: it demolishes every ride, removes all
  guests, staff and litter, shrinks the map to 5x5 (which also drops the old guest spawns) and
  grows it to 130x130 (128x128 playable), flattens every tile to grass at height 14, sets the land
  inside owned by the park, builds a path in from the map edge to a park entrance with a guest
  spawn and two path tiles inside, and saves "BipOps Park": sandbox (no money), objective "have
  fun", every item researched, the source park's 158 ride and 358 small-scenery objects. Guests
  walk in once the park is open (5 inside after 100 s in a test). Takes ~5 s.

A later start never replaces a park: it loads the newest save that `parkinfo` can read
(`bipops-park.park` or an autosave), skipping a cut one.

## Start, ready signal and player count

`start.sh` launches `openrct2-cli host <park> --headless --port $OPENRCT2_PORT --user-data-path
/game/openrct2-data` (stdout line-buffered through `stdbuf`; colour codes stripped from the log).

Our plugin `plugin/bipops-server.js` is type `local`: OpenRCT2 never sends it to players (only
`remote` plugins are sent). It listens on `127.0.0.1:11780` (OpenRCT2 lets plugins listen on
localhost only):

- `GET /status` gives `{"players": N, "park": "...", "ticks": T}`. N is the number of connected
  players without the server itself (headless OpenRCT2 lists the server as a player, so
  `network.numPlayers` would always be at least 1). svc-metrics polls it (strategy `http`); its
  first answer is the ready signal. The plugin starts after "Listening for clients on *:11753",
  once the park is loaded, so ready means players can join.
- `GET /save` saves the park. A plugin may save only inside a game-state hook in multiplayer
  ("Game state is not mutable in this context" otherwise), so the request waits for the next
  `interval.tick` (~0.2 s).
- `!admin <password>` in chat: see Rights.

Proven with a protocol-level test client (OpenRCT2's own `openrct2-cli join --headless`
connects but never authenticates): the count was 1 with one player and 2 with two, 0 after they
left, and svc-metrics reported the same `active_player_count` with `server_ready: true`.

## Rights

New players join the `User` group by default (OpenRCT2's own default is `Spectator`, chat only).
`User` may build, demolish, terraform, run rides, staff, finances and pause, but not kick, change
groups, use cheats, edit tiles or the scenario options. The plugin sets `network.defaultGroup` at
each start (`OPENRCT2_DEFAULT_GROUP=spectator` makes it chat only), and OpenRCT2 writes it to
`groups.json`.

To become admin without a console, a player types `!admin <OPENRCT2_ADMIN_PASSWORD>` in chat.
The plugin clears the message (nobody sees it, it is not logged), moves the player to `Admin`,
and answers only that player. OpenRCT2 stores the group with the player's key hash in
`users.json`, so it stays after a restart. Five wrong tries per connection are allowed; with no
admin password set the command only answers that none is set.

## Stop and saves

OpenRCT2 exits on SIGTERM **without saving**. It runs with TERM and INT blocked; on a stop
`start.sh` asks the plugin for `/save`, waits for the answer (the file is written), and ends the
server with SIGHUP. Measured: the game exited 231-331 ms after the stop request, the whole stop
with the backup took 445-547 ms, and the saved park matched the copy in the stop snapshot (md5).
The default 10 s grace is plenty. Between stops, autosaves (5 minutes by default) and the backup
every 10 minutes bound what a crash can lose.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| `OPENRCT2_PORT` (11753) | TCP | Game. Players connect to `<address>:<outside port>`; the outside port may differ (tested 21753 outside, 11753 inside) |
| 11780 | TCP, 127.0.0.1 only | Our plugin (status, save); not published |
| 11754 | UDP | OpenRCT2's LAN discovery answer (fixed number); not needed over the internet, not published |

Two servers on one host do not clash (two containers, both 11753 inside, 21753 and 21754
outside, joined at the same time).

## Memory and CPU

Measured on 0.5.8 with the game running at normal speed: the empty 128x128 park ~128 MB RSS and
~13% of one core; "Grand Valley Amusement Park" (a full title park: 120 rides, ~1,800 guests,
913 objects) ~176 MB RSS (peak 183 MB) and 15-17% of one core. OpenRCT2 simulates on one thread.
Disk: 51 MB install, parks of 12 KB (empty) to 0.6 MB, 10 autosaves.

## Testing

- Three clean installs from empty volumes: ready after 87, 95 and 89 s (install of the 93 MB
  download, empty park, first save).
- Stop + restart, three times: the park resumed (game ticks continued from the save) with the
  same settings; the stop backup held the same park file.
- Backup + restore through the svc-metrics API, with the live save replaced by junk first: the
  restored file matched the snapshot and the game relaunched on it.
- An empty server ran 30+ minutes without exiting, autosaving every minute (setting 1).
- Joins with a protocol-level test client: the right password works, a wrong one gets "bad
  password", none gets "password required", another version gets "bad version", a third player
  with `OPENRCT2_MAX_PLAYERS=2` gets "server full"; the game-info reply showed the name (with
  quotes), greeting, slot count and password flag from the settings.
- A real OpenRCT2 client joining over the internet has not been seen yet (needs a person with
  the original game).

## Docker run

```sh
docker run -d --name openrct2 \
  -p 11753:11753/tcp \
  -v openrct2-game:/game -v openrct2-backups:/backups \
  -e BIPOPS_GAMESERVER=openrct2 \
  -e OPENRCT2_SERVER_NAME="Our Park" \
  -e OPENRCT2_PASSWORD=secret \
  -e OPENRCT2_ADMIN_PASSWORD=admin-secret \
  justmiles/bipops:latest
```
