# DDNet (Teeworlds)

Dedicated server for [DDNet](https://ddnet.org/) (DDraceNetwork), the co-op race and obstacle
game built on Teeworlds. It runs DDNet's own **Linux x86_64 build** (`DDNet-Server`, native,
headless). The build comes from `ddnet.org`, not Steam: `install.sh` downloads it at every start,
so the game files are never part of the image. Tested 2026-12-31 on DDNet 20.3 (the newest
release) and 20.2.1.

No account is needed to download, to run the server, or to join it: players type the address in
the game (free on Steam, app 412220, or from ddnet.org).

**Licences.** DDNet's code is under the zlib-style Teeworlds/DDNet licence (`license.txt`), which
allows commercial use. `license.txt` puts everything under `data/` under CC-BY-SA 3.0 except
assets, fonts, languages and skins, which have their own licence files. Checked in the 20.3 Linux
download (the server files we host and the client players use):

| Files | Licence |
|-------|---------|
| `data/maps/` (Gold Mine, LearnToPlay, Sunny Side Up, Tsunami, Tutorial) | CC-BY-SA (`data/maps/license.txt`; Sunny Side Up's grass is from Teeworlds, Apache 2.0) |
| `data/maps/` Teeworlds maps (ctf*, dm*), `data/maps7/` | CC-BY-SA 3.0 (`data/` rule; `maps7` are conversions) |
| `data/skins/` | zlib, CC-BY, CC-BY-SA, CC0 (`data/skins/license.txt`) |
| `data/assets/entities/` | CC-BY-SA 3.0 |
| `data/languages/` | CC-BY-SA 3.0 |
| `data/fonts/` | DejaVu (Bitstream Vera licence), Font Awesome Free, Glow Sans J and Source Han Sans (SIL OFL 1.1) |
| everything else under `data/` (audio, mapres, themes, gui images) | CC-BY-SA 3.0 |

No file carries a non-commercial term (the only `NC` in the download is New Caledonia's country
code). The client also ships `discord_game_sdk.so` (Discord's redistributable SDK); `install.sh`
does not unpack it. Only the maps in the official download are offered: player-made maps from
DDNet's map collection carry no licence for us and are not installed.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `DDNET_PORT` | `8303` | Game port, UDP (`sv_port`, set explicitly: port 0 would let the server pick 8303-8310) |
| `DDNET_VERSION` | `stable` | `stable` follows the newest release from `https://update.ddnet.org/update.json` (checked at each start), or a release such as `20.2.1` |
| `DDNET_SERVER_NAME` | `BipOps DDNet Server` | `sv_name` |
| `DDNET_PASSWORD` | (empty) | `password`; empty means anyone with the address can join |
| `DDNET_MOTD` | `Welcome! Type /help in chat for commands.` | `sv_motd`, shown on join (`\n` starts a new line) |
| `DDNET_MAX_CLIENTS` | `32` | `sv_max_clients`, 2-128 (set by the size tier) |
| `DDNET_MAX_CLIENTS_PER_IP` | `8` | `sv_max_clients_per_ip`, 1-128, at most the max clients. The game's default is 4, which stops a family or LAN party behind one address; 8 also covers each player's dummy (second tee) |
| `DDNET_MAP` | `Tutorial` | Start map: `Tutorial`, `LearnToPlay`, `Gold Mine`, `Sunny Side Up` or `Tsunami` (the DDNet race maps in the download) |
| `DDNET_MAP_VOTES` | `true` | Add a vote option per race map, so players can switch maps in game (F2 vote menu) |
| `DDNET_TEAMS` | `optional` | `sv_team`: `optional` (players may form teams), `off`, `required` (must race in a team) or `solo` |
| `DDNET_VOTE_KICK` | `true` | `sv_vote_kick`. Off: a kick vote becomes a 5-minute mute vote (the game's own behaviour) |
| `DDNET_RCON_PASSWORD` | (empty) | Full remote console (admin). Empty: a random password per start that nobody gets |
| `DDNET_RCON_MOD_PASSWORD` | (empty) | Moderator remote console (kick, ban, mute, force votes, plus helper commands). Empty: off |

Free text (name, password, MOTD, rcon passwords) has control characters (line breaks) removed, is
cut to fit the console's 511-byte line, and is written as one quoted, escaped value, so it can
never end its string early or run another command. Tested with `Evil"; shutdown; sv_name "pwned`
as the name and `pw;sv_register 1 # x` as the password: both are kept as plain text and the
password works. Invalid values fall back to the default with a warning in the log. Mods are not
offered.

## Files and the config

| Path | Contents |
|------|----------|
| `/game/ddnet` | The server (`DDNet-Server`, `data/`, `license.txt`), replaced as a whole on an update |
| `/game/ddnet-data` | The backupdir |
| `/game/ddnet-data/ddnet` | The server's user dir (`XDG_DATA_HOME=/game/ddnet-data`), not backed up: `autoexec_server.cfg` and `reset.cfg` (written at every start, mode 600), the live ranks database `ddnet-server.sqlite` (+ `-wal`, `-shm`) |
| `/game/ddnet-data/bipops-ranks/ddnet-server.sqlite` | The consistent copy of the ranks database the backups hold |
| `/game/ddnet-data/.ranks-version` | Newest DDNet version that used the ranks database |

The server reads `autoexec_server.cfg` from its user dir before `data/`; `install.sh` also
deletes the stock `data/autoexec_server.cfg` (it turns on cheat commands with `sv_test_cmds 1` and
adds votes that shut the server down). Fixed settings: `sv_register 0`, `ec_port 0` (external
console closed), `sv_test_cmds 0`, `sv_auto_demo_record 0`, `sv_tee_historian 0`,
`sv_shutdown_when_empty 0`, `logfile ""` (stdout only), `sv_rescue 1`, and the stock config's
extra helper and moderator command rights.

**Team mode.** With `sv_ddrace_tune_reset 1` the server sets `sv_team` back to 1 at every map
load and then runs `sv_reset_file`; so `sv_team` lives in the generated `reset.cfg`. Tested: with
`DDNET_TEAMS=off`, `/team 5` answers "Teams are disabled" on the first map and after a map vote.

**Remote console.** What an admin can do, checked on 20.3: change most settings for the running
session (`sv_name`, `password`, rcon passwords, `sv_register`), change map, kick and ban, and
`shutdown` (the server exits; BipOps restarts it). It cannot read or run files outside the game's
own folders (`exec /tmp/x`, `exec ../../x` and `exec /proc/self/environ` fail to open), cannot
run shell commands, and cannot change `sv_port`, `bindaddr`, `logfile`, `sv_max_clients` or
`sv_test_cmds` ("cannot be changed right now"). `ec_port` is only read at start: setting it at
runtime opens nothing. Nothing an admin changes outlives a restart (the config is rewritten). The
log shows `authed with key='default_admin'` / `'default_mod'` and the commands run, never the
password. A moderator's `sv_name` is refused, a moderator's `kick` works.

## Install and updates

`install.sh` runs at every start (update-game, as `bipops`):

- `stable` reads the newest release with server builds from `update.ddnet.org/update.json` (the
  list DDNet's own updater reads, newest first). A pinned version installs exactly that release.
- The archive `DDNet-<version>-linux_x86_64.tar.xz` from `https://ddnet.org/downloads/` is checked
  against `https://ddnet.org/downloads/sha256sums.txt` before use. Only the server, `data/`,
  `storage.cfg` and `license.txt` are unpacked (the client and map tools are not needed).
- The checked build is unpacked next to the installed one and swapped in with two renames. A
  failed download, a missing checksum (unknown version) or an unreachable ddnet.org keeps the
  installed build (`Keeping installed DDNet 20.3.`).
- A version older than `.ranks-version` is refused (`Refusing DDNet 20.2.1: the ranks database was
  last used by 20.3 ...`), and `start.sh` refuses to start an older build on that database (after
  a restore or a manual change).
- A first install from an empty volume took 67-68 s to the ready line (3 of 3, at the 15 MB/s
  test write cap); most of it is the image's SteamCMD self-update, the install itself ~15 s.

**Client and server versions** need not match: a 20.3 client joins a 20.2.1 server (tested), and
DDNet servers also take older Teeworlds 0.6 and 0.7 clients.

## Start, ready signal and player count

`start.sh` writes the config, then a manager asks the server for its info over UDP every 30 s
(`ddnet-info.py`: DDNet's extended `gie3` request, answered with `iext`, no login; the request
the in-game browser sends). The extended reply counts every connected client exactly up to 128
(the vanilla reply stops at 16).

- **Ready:** `[bipops] DDNet server ready: map <map>, players can join on UDP port <port>` is
  printed after the first answer. The server binds the socket and loads the map before its own
  `server: version 20.3 on linux amd64` line and only answers info requests from its main loop,
  where it also accepts players. A real client joined right after it each time.
- **Players:** `[bipops] Players online: N` on change and every 10 minutes (svc-metrics
  `logregex.count_pattern`). Spectators and dummies count. Every line the server prints starts
  with a timestamp, so no player text (names, chat) can start a line with `[bipops]`. Tested with
  real DDNet 20.3 clients: 1, 2, 0 after they left; svc-metrics reported `active_player_count` 2,
  then 0.

## Stop, ranks and backups

The server shuts down cleanly on SIGTERM (`server: interrupted`, kicks players with "Server
shutdown", closes the database) in ~0.2 s. Its handler then resets to the default, so a second
TERM would kill it mid-shutdown: `bip-stop-game` sends the TERM, and the trap only sends its own
if the server is still running 3 s later.

Ranks and team saves live in `ddnet-server.sqlite` (SQLite in WAL mode; the server waits forever
on a lock rather than failing). The live file is never backed up directly. `ranks-copy.py` takes
a consistent copy with SQLite's online backup API into `bipops-ranks/` once the server is ready,
then within 30 s of every change (the manager compares the database and WAL size and mtime every
30 s; the copy takes well under a second for a small database), and again after every stop. Tested: 15
copies taken while another connection committed 3000 rows all passed `quick_check` and
`integrity_check`, and the server kept answering. A copy that differs from the one `start.sh`
wrote last came from a restore: it replaces the live database at the next start (the replaced
one goes to `/game/.ddnet-ranks-before-restore`).

A stop with `docker stop -t 30`: game exited after 0.95 s, ranks copy written, stop backup 0.2 s,
all done in 1.2 s. **A stop loses nothing.** A backup taken while the server runs (every 10 minutes, or via the
API) holds the ranks from at most ~30 s before it; a crash keeps the live database, which SQLite
recovers.

Tested: a rank row (`RankKeeper`, 42.50 on Tutorial) was answered by `/rank RankKeeper` in game,
kept through a stop and start, and came back after it was deleted from the live database and the
snapshot was restored through the management API ("Restored ranks loaded from the backup").

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| `$DDNET_PORT` (8303) | UDP | Game and server info |

The outside port can differ from the inside one: clients joined `172.17.0.1:41303` and
`172.17.0.1:41304` mapped to two servers' 8303 on one host, each server counting its own player.
The external console stays closed. The server is never registered on DDNet's public master list:
`sv_register` would register the address the master sees, and a public listing could not be
checked from the test host, so players join by address.

## Memory and CPU

An empty server on Tutorial: 38-39 MB RSS (container 48 MB). With a 10 MB map from DDNet's map
collection (Abyss, test only) and a player on it: 124 MB. The server process used no measurable
CPU while idle. Measured egress: 18 kbps per connected (idle) player with 4 players.

## Testing

Real DDNet 20.3 clients ran headless in a test container (Xvfb with Mesa software GL, the same
Linux download, `cl_input_fifo` to drive their console): joins, a wrong or missing password
("Wrong password"), the per-address limit ("Only 2 players with the same IP are allowed"), the slot
limit ("This server is full"), map votes, team mode, rcon logins and the player count. The game
client only sends the `password` setting on a reconnect to the same address (as the game's own
password dialog does), so the tests set it over the FIFO and reconnect.

## Docker run

```sh
docker run -d --name ddnet \
  -p 8303:8303/udp \
  -v ddnet-game:/game -v ddnet-backups:/backups \
  -e BIPOPS_GAMESERVER=ddnet \
  -e DDNET_SERVER_NAME="My DDNet Server" \
  -e DDNET_PASSWORD=secret \
  justmiles/bipops
```
