# Xonotic

Dedicated server for [Xonotic](https://xonotic.org/), the free and open source arena shooter on
the DarkPlaces engine. It runs the official release's own **Linux x86_64 dedicated server**
(`xonotic-linux64-dedicated`, native, headless). Xonotic is not on Steam: `install.sh` downloads
the release zip from the project's own site, so the game files are never part of the image.
Tested 2026-12-31 on Xonotic 0.8.6 (the newest release; released 2023-06-20).

No account is needed to download, to run the server, or to join it: players get the free game
from https://xonotic.org/download/ and join by address.

**Licences.** `COPYING` in the release puts everything in official Xonotic releases under the
GPL version 3 or later, and the DarkPlaces engine under the GPL version 2 or later. Checked in the
0.8.6 zip (the server files we host and the client players use): every licence, readme and notes
file in the release and in each `.pk3` (`font-unifont`, `font-xolonium`, `data`, `maps`, `music`,
`nexcompat`, `xoncompat`) was read, and the whole content of every `.pk3` was searched for
"non-commercial", "noncommercial", "creative commons", "CC-BY" and "all rights reserved".

| Files | Licence / notes |
|-------|-----------------|
| Engine, game code, data, maps, music | GPL-3+ (`COPYING`), engine GPL-2+ |
| `maps/atelier` | GPL-3+ (`maps/atelier.license.txt`) |
| `maps/trident` | GPL-3 (`maps/trident.LICENSE`) |
| `textures/phillipk1x`, `phillipk2x` | GPL-2+ (`_GPL.txt`; "feel free to edit") |
| `env/hip_inter` (nexcompat) | "Modify however you like, just cred me" (hipshot) |
| Egyptian textures (Simon O'Callaghan) | distributed under the GPL with permission (`Docs/egyptsoc/permission.txt`) |
| `fonts` | GNU Unifont (GPL-2+ with font exception), Xolonium (GPL-2+ with font exception) |

No file carries a non-commercial term: the only two "noncommercial" hits are the GPL's own text
(section 6c in `maps/trident.LICENSE` and in the GPL header of the data pack's `averagewidth.pl`).
Only the official maps are offered: maps from outside the release have their own terms and are
never installed or downloaded (see "Data sent to the project" below).

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `XONOTIC_PORT` | `26000` | Game port, UDP (`port`) |
| `XONOTIC_SERVER_NAME` | `BipOps Xonotic Server` | `hostname`. `"` becomes `'`, `\` and `$` are dropped (see below) |
| `XONOTIC_MOTD` | `Welcome! Have fun.` | `sv_motd`, shown in the join dialog |
| `XONOTIC_MAX_PLAYERS` | `16` | `maxplayers`, 2-32 (player slots including spectators; set by the size tier) |
| `XONOTIC_GAMETYPE` | `dm` | Game mode: `dm` (Deathmatch), `tdm` (Team Deathmatch), `ctf` (Capture the Flag), `ca` (Clan Arena), `ft` (Freeze Tag), `dom` (Domination), `kh` (Key Hunt), `lms` (Last Man Standing), `ka` (Keepaway), `duel` |
| `XONOTIC_TIME_LIMIT` | `-1` | Minutes per match (`timelimit_override`): `-1` the map's own, `0` none, else 1-300 |
| `XONOTIC_SCORE_LIMIT` | `-1` | Frags/captures/points to win (`fraglimit_override`, or the mode's own: `capturelimit_override`, `g_ca_point_limit`, `g_freezetag_point_limit`, `g_domination_point_limit`, `g_keyhunt_point_limit`, `g_keepaway_point_limit`, `g_tdm_point_limit`, `g_lms_lives_override`): `-1` the map's own, `0` none |
| `XONOTIC_BOTS` | `0` | `minplayers`: bots fill the match up to this many players (0-32, at most the max players). Bots only play while at least one human is on |
| `XONOTIC_BOT_SKILL` | `5` | `skill`, 0 (easiest) to 10 |
| `XONOTIC_MAP_VOTING` | `true` | `g_maplist_votable 6` (vote between 6 maps at match end) or `0` (next map in the shuffled list) |
| `XONOTIC_GAMETYPE_VOTING` | `false` | `sv_vote_gametype`: a game mode vote before the map vote, between the ten modes above |
| `XONOTIC_PLAYER_VOTES` | `true` | `sv_vote_call`: players can call votes (restart, map, time, kick, add/remove bots, ...) |
| `XONOTIC_ADMIN_PASSWORD` | (empty) | Restricted remote console (`rcon_restricted_password`, see "Admin"). Empty: nobody. Spaces are removed (the engine reads a space as a separator between passwords) |

Each setting was read back on the running server's console (`hostname`, `sv_motd`, `maxplayers`,
`timelimit`, `fraglimit` (the active limit, also for CTF captures), `minplayers`, `skill`,
`g_maplist_votable`, `sv_vote_gametype`, `sv_vote_call`), the mode and map from the server's info
reply, and bots joined with the first player. The map and mode vote screens themselves could not be
seen: the headless client never leaves the end-of-match scoreboard (the server holds it until every
player has pressed a key or left; with nobody on it changes map at once).

Every match uses all official maps that support the mode (`g_maplist ""`, shuffled). Each mode
offered has official maps (from the maps' own `.mapinfo`): dm 18, tdm 18, ctf 9, ca 19, ft 19,
dom 12, kh 18, lms 18, ka 18, duel 11. Race, CTS, Nexball, Onslaught, Assault and Invasion are not
offered (one to three maps each). Invalid values fall back to the default with a warning in the
log. Mods are not offered.

**Free text.** The config is console commands: a line break or `;` outside quotes ends a command,
`//` starts a comment, inside quotes only `\"` and `\\` are escapes, and `$name` is replaced with
that setting's value everywhere, inside quotes too (`$$` is a literal `$`). So every text value has
control characters removed, `\` and `"` escaped and `$` doubled, and is written in quotes. Tested
with the name `Inj "; quit; set x $rcon_restricted_password ${rcon_restricted_password} // c \" \`
and the MOTD `m $$ \n line`: both read back unchanged on the console and nothing else ran.

**Server name and the client.** The 0.8.6 client puts the server name into a quoted console
command of its own, so a `"` in the name ends that string and the rest runs on every joining
client: with the name `a"; quit; echo "b` the real client quit about 8 s after joining, every
time (with `a; quit` or the same text as the MOTD it stayed). So the name has `"` replaced by
`'`, and `\` (the field separator of the server info reply) and `$` dropped.

## Files

| Path | Contents |
|------|----------|
| `/game/xonotic/` | The release's Linux server: `xonotic-linux64-dedicated`, `data/*.pk3` (game, maps, compatibility packs, fonts; ~1.04 GB), `key_0.d0pk` (the master public key), `COPYING`, `GPL-2`, `GPL-3`, `.bipops-version` |
| `/game/xonotic-data/` | The server's user dir (`-userdir`) and the **backupdir** |
| `/game/xonotic-data/key_0.d0si`, `key_0-public-fp.txt` | The server's own crypto key, made at the first start; players see the server as this id |
| `/game/xonotic-data/data/data/server.db` | Game records (race and CTS times, and other per-map records), written by the server at every map change and at quit |
| `/game/xonotic-data/bans.txt` | The ban list (see "Bans") |
| `/game/xonotic-data/data/server.cfg` | Written by `start.sh` at every start; mode 600; holds the admin password and is left out of backups |

## Install

`install.sh` runs at every start as `bipops`:

- The version is **pinned** (`VERSION=0.8.6` in `install.sh`). Releases are rare (0.8.5 in 2022,
  0.8.6 in 2023) and the site has no machine-readable "latest" index (the download page only lists
  files), so a new release is a deliberate change to `install.sh`.
- The zip is `https://dl.xonotic.org/xonotic-<version>.zip` (~1.24 GB, client and server for all
  systems; no account). Its sha512 is **pinned** in `install.sh` per version, and the site's own
  list `https://dl.xonotic.org/xonotic-<version>.sha512` must agree when it can be read (there is
  no signature). A zip that fails the check is deleted.
- Nothing is downloaded when the pinned version is installed. A cut download is kept in
  `/game/.xonotic-download` and resumed at the next start (`curl -C -`); the installed version
  stays in place until a checked new one is unpacked next to it and swapped in.
- Only what the Linux server needs is unpacked (~1.04 GB on disk): the dedicated binary, the
  game, map, compatibility and font packs, the master public key and the licence files. The
  client binaries, the music pack (110 MB), the sources and the Windows/macOS files are left out,
  and the zip is deleted after the install. The disk needs ~2.4 GB free for the first install.
- `start.sh` checks the install again (update-game ignores `install.sh`'s exit status).

Measured at the 15 MB/s test write cap, from an empty volume to the ready line: 230 s, 244 s and
187 s, three runs in a row (download 1-3 minutes, unpack ~70 s, then steamcmd's self-update and the
server boot). A start with the version installed is ready ~5 s after steamcmd.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| `XONOTIC_PORT` (26000) | UDP | Game and server info queries |

The outside port does not have to match: a client joined through host port 41000 mapped to
26000 inside. Two servers on one host (each 26000 inside, 41001 and 41002 outside) ran at the same
time and each took its own player.

## Public list

`sv_public 0`: the server is never sent to Xonotic's master servers, so it is not in the in-game
server list. Players join by address (in-game: Multiplayer, then type `<address>:<port>` and
Join, or the console command `connect <address>:<port>`). Listing is not offered: the master server
would see the address of the outgoing heartbeat, which behind the platform's NAT is not the
forwarded game port, and this could not be tested from here.

## Data sent to the project

The engine's libcurl is turned **off** for the whole server (`cl_curl_enabled 0`, on the command
line, because the stock startup config asks `ca.xonotic.org` to sign the server's key before
`server.cfg` runs). That stops every outgoing HTTP request: the player statistics report to
`stats.xonotic.org` (`g_playerstats_gamereport_uri`, also cleared), weapon statistics
(`sv_weaponstats_file`, cleared), the key signature request, ban list sync (`g_ban_sync_uri`,
cleared) and the console `curl` command. The server key stays unsigned, which only means the
server's id is not vouched for by Xonotic's CA; players join normally. The log shows `curl
failed` once at start for the signature request.

What stays on: nothing is sent to Xonotic's servers. Players' clients may still talk to Xonotic's
own services themselves (their own stats, the server list); that is their choice.

**Map downloads.** No download URL or package list is handed to clients (`sv_curl_defaulturl
""`, `sv_curl_serverpackages ""`, `sv_curl_serverpackages_auto 0`), the engine's built-in
download protocol is off (`sv_allowdownloads 0`; the server still sends its own `csprogs.dat`,
the game code clients need), and the server cannot fetch anything itself (curl off). Votes and the
admin console cannot change any of this: votes only offer `restart fraglimit gotomap nextmap
endmatch reducematchtime extendmatchtime allready resetmatch kick cointoss movetoauto shuffleteams
bots nobots`, and `gotomap` only loads installed maps.

## Admin

The full remote console (`rcon_password`) stays **empty**, so nobody has it. It could run any
console command: `curl` (download files into the user dir and load them), `writeconfig` and
`condump` (write files in the user dir), `quit`, `port`, `net_address` and the password settings.
DarkPlaces keeps all file access inside its game dirs (no absolute paths or `..`), and it has no
command that runs programs, but that is still more than a server owner needs.

`XONOTIC_ADMIN_PASSWORD` sets the **restricted** remote console (`rcon_restricted_password`), with
`rcon_secure 1` (time-based HMAC, the password is never sent in clear). It may run only:
`restart fraglimit timelimit chmap gotomap nextmap endmatch reducematchtime extendmatchtime
allready resetmatch kick kickban cointoss movetoauto shuffleteams bots nobots movetored movetoblue
movetoyellow movetopink movetospec status who say banlist unban teamstatus gametype`. The engine
refuses any line with `;` or control characters in restricted mode. Tested with the real client
(`rcon_password <pw>`, `rcon_address`): `status`, `timelimit 7` (read back 7), `say hi`, `kick`,
`kickban` and `banlist` ran; `quit`, `set sv_public 1`, `exec server.cfg`, `curl --pak ...` and
`cvar rcon_restricted_password` were denied ("server denied rcon access").

In game: open the console and type `rcon_password <password>` once, then `rcon <command>` (the
game's default `rcon_secure` is already 1).

**Vote masters** are off (`sv_vote_master 0`, `sv_vote_master_callable 0`, no master password;
0.8.6 defaults already): a master could run vote commands without a vote.

There is no join password: Xonotic has none (no server-side password setting in the engine or the
game code), so it is not offered. `kickban` and the ban list are the tools to keep someone out.

## Bans

Xonotic keeps its bans in the setting `g_banned_list` (address or key id, then seconds left), and
a DarkPlaces dedicated server never writes its `config.cfg` (`Host_SaveConfig` skips dedicated
servers), so on a plain server every ban is lost at a restart. `start.sh` types
`echo BIPOPSBANS <nonce> $g_banned_list` on the console every 30 s and at stop;
`xonotic-filter.pl` takes that line out of the log and writes `bans.txt`, and
`xonotic-config.py` puts the list back into `server.cfg` at the next start. The nonce is made per
launch and never shown to players, so no chat line can write the file. Tested: a `kickban` by
the admin, then a stop and a start: `banlist` showed the same ban (172.17.0, the engine bans the
/24) with its time left.

## Stop and save

The engine installs no SIGTERM handler: a TERM kills it at once and the server writes nothing
(no records, no bans). `start.sh` runs the server with TERM and INT ignored (the ignore survives
exec) and the stop trap saves the ban list and types `quit` on the console, which shuts the game
down cleanly (writes `server.db`) and exits. Measured (`docker stop -t 30`): the game exited
232-466 ms after the stop request, `server.db` and `bans.txt` were written during the stop, and
the whole stop including the stop backup took under 0.7 s. If the server does not quit within
8 s, `start.sh` kills it (records since the last map change are lost).

What a stop can lose: nothing that was saved. `server.db` is also written at every map change, the
ban list every 30 s.

## Ready signal and player count

`start.sh` asks the server for its info over UDP every 30 s (`getinfo`, the request the server
browser and the master servers send; no login) with `xonotic-info.py`. The engine builds the reply
itself: `clients` (connected slots) and `bots` (slots without a network connection), so players =
clients - bots. Both come before the server name and map in the reply, and the game's own status
text has backslashes removed, so no name or chat can change them.

- Ready: `[bipops] Xonotic server ready: <map> mode=<mode>, ...` once the reply shows a real map
  (not the `_init` loading map) and a running match. Seen 5 s after the launch on an installed
  server; a real client joined right after it every time.
- Players: `[bipops] Players online: N` on change and every 10 minutes, matched by the
  `logregex.count_pattern`. Proven with the real Xonotic 0.8.6 client running headless (GLX under
  Xvfb with Mesa llvmpipe, in a test container): one player with 4 bots reported 1, two players
  reported 2, 32 bots and no player reported 0 (so idle shutoff can stop a bots-only server), and
  a third client on a 2-slot server was dropped at once.
- Server output starting with `[bipops` is indented by one space by `xonotic-filter.pl`: chat
  lines start with the player's name, so no one can print a fake ready or count line.

## Resources

Measured with `docker stats` on Xonotic 0.8.6:

| Case | Memory | CPU (one core = 100%) |
|------|--------|-----|
| Empty server (map loaded) | ~470 MiB | 3-7% |
| 32 bots, skill 8, CTF on `catharsis` (the largest official map, 38 MB) | ~600 MiB | 16-27% |
| One real player + 2 bots | ~480 MiB | ~5% |

Network: ~35 kbps from the server per connected player (headless client on `atelier`, 30 s).
Bots are simulated by the server and cost more CPU than human players (whose movement the clients
predict).

## Tests (2026-12-31, JUST-140)

- Three clean installs in a row from empty volumes, ready in 230 s, 244 s and 187 s.
- `scripts/verify-gameserver.sh xonotic --image justmiles/bipops:sha-da90ee4 --port 26000` passed.
- Backup and restore through the management API on `sha-da90ee4`: the server key was overwritten
  after a backup, the restore put it back (same md5 and fingerprint) and the server was ready again
  ~5 s later; restores took 3 s on a settled server. A restore of the ban list brought the ban back.
- Stop and second start: bans, key and `server.db` kept, settings the same.
- An empty server ran for 30+ minutes (no player since 11:16, still answering at 11:46) without
  exiting; memory stayed ~500 MiB.

## Docker run

```bash
docker run -d --name xonotic \
  -v xonotic-game:/game -v xonotic-backups:/backups \
  -p 26000:26000/udp \
  -e BIPOPS_GAMESERVER=xonotic \
  -e XONOTIC_SERVER_NAME="My Xonotic Server" \
  -e XONOTIC_GAMETYPE=ctf \
  -e XONOTIC_ADMIN_PASSWORD=change-me \
  justmiles/bipops:latest
```

## Joining

1. Get the free game from https://xonotic.org/download/ (Windows, Linux, macOS; no account).
2. Start Xonotic, open Multiplayer, type the server address with its port (for example
   `203.0.113.5:26000`) in the address field and press Join. Or open the console (Shift+Esc) and
   type `connect 203.0.113.5:26000`.

The server is not in the in-game server list (see "Public list").
