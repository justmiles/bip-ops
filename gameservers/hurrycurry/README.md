# Hurry Curry!

Dedicated server for [Hurry Curry!](https://hurrycurry.org/), a free and open source co-op
cooking game for small groups (the style of Overcooked). The server is the project's own
Rust program (`hurrycurry-server`) with its game data (maps, recipes), built into the image from
the tagged upstream source (Dockerfile stage `hurrycurry-builder`, `/opt/hurrycurry`), native
x86_64, no X. Nothing is downloaded at start. Tested 2026-12-31 on version 3.1.2
(commit 95c59556, protocol 13).

Players need the free game (Windows, Linux, Android, Flatpak, itch.io; see hurrycurry.org). No
account is needed to download, to run the server, or to join it.

## Licences

Checked in the repository (https://codeberg.org/hurrycurry/hurrycurry, tag `v3.1.2`) and in the
game's own credits (`client/gui/menus/main/about.gd`):

| Files | Licence | What the server holds |
|-------|---------|-----------------------|
| Code, maps, recipes, tiles (`data/`), locale | AGPL-3.0-only (`COPYING`) | the server binary and `data/` |
| 3D models | kenney.nl and Kay Lousberg (CC0); Poly by Google and "jeremy" (CC-BY 3.0) | client only |
| Sounds | Dryoma, Koops, InspectorJ, Dillon Becker, Ellr, toyoto, Cpfcfan10 (CC-BY 4.0); deleted_user_877451 (CC-BY 3.0); Quaternius, Ekrcoaster (CC0) | client only |
| Music | Debussy, "Reflets dans l'eau" (bars 1-35), played by Giorgi Latso, adapted by Asuas (CC-BY-SA 4.0; the ogg tags name the same recording) | client only |
| Fonts | Josefin Sans, Sansita Swashed, Azaret, Noto Sans (SIL OFL 1.1) | client only |
| Other art | controller and arrow SVGs (CC-BY 4.0, CC0) | client only |

No file in the server or the client has non-commercial terms. The client shows these credits in
its About menu, which covers the CC-BY attribution in the game players run.

**AGPL as a host.** BipOps changes the server (`server.patch`, see Safety), so section 13 of the
AGPL applies: every player who uses the server over the network must be offered its source. The
server's message of the day, shown on the screen in the lobby, always ends with a line pointing
at this folder (`start.sh`, `SOURCE`); the folder holds the patch, and the Dockerfile names the
upstream tag and commit it applies to. The image on Docker Hub also carries the program, so the
same source (this repository) must stay available for every published image (sections 4-6). If
the patch is dropped (an upstream fix), the server is unmodified and only the upstream source
needs to stay reachable, which the project publishes itself.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `HURRYCURRY_PORT` | `27032` | Game port, TCP (WebSocket, `--listen 0.0.0.0:<port>`) |
| `HURRYCURRY_SERVER_NAME` | `A BipOps Hurry Curry! Server` | `--server-name`, shown on the lobby screen (up to 64 characters, control characters removed) |
| `HURRYCURRY_MOTD` | (empty) | `--motd`, the message of the day on the lobby screen (up to 256 characters, one line). The source line is always added after it |
| `HURRYCURRY_SKIP_VOTING` | `false` | `true`: `--skip-voting`, every start or end of a game a player asks for happens at once. `false`: the other players vote (the game's default) |

The settings are command-line arguments passed as an argument array (the server reads no
configuration file), so no value can add another option. There is **no password** and **no
player-limit setting**: anyone with the address can join, up to the server's fixed limit of 64
players per game (including bots).

Not offered: `--lobby` (another map as the lobby), `--inactivity-timeout` (60 s, idle players are
removed), `--vote-initiate-cooldown`, `--vote-timeout`, `--tickrate`, `--save-replays`. The
`--register` (public server list), `--mdns` and `--upnp` options are compiled out
(`--no-default-features`).

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 27032 | TCP | Game (WebSocket, unencrypted `ws://`) |

Only the game port is needed. 27033 (registry and local discovery), 27034 (lobby server) and
27035 (map editor) belong to other programs of the project and are not run.

The outside port does not have to match: the game's **Play** menu takes `host:port` in its
address box, and nothing in the protocol carries the port. Two servers on one host each need
their own outside port (tested: host ports 41032 and 41033 to two containers, both joined).

## Joining

In the game: **Play**, type `<address>:<port>` in the address box at the top and press
**Connect**. Without a scheme the game adds `ws://` (and `:27032` when no port is given). The
native game connects without encryption; it does not insist on `wss://`.

The **browser version** (hurrycurry.org) is served over https and a browser does not open an
unencrypted `ws://` connection from such a page, so browser players cannot reach these servers:
players need the free game.

**Versions.** The server sends its protocol major version first and the game closes the
connection with a version mismatch message when it differs. Protocol 13 is spoken by every 3.1
release (3.1.0, 3.1.1, 3.1.2); 3.0.x games (protocol 11) are refused. The server version is set
in the Dockerfile (`HURRYCURRY_VERSION` + `HURRYCURRY_COMMIT`), so a new upstream release comes
with a runtime release; check `server/protocol/Cargo.toml` of the new tag: a new major protocol
version means older games are refused until players update.

## What is saved

The server keeps one file: `hurrycurry/scoreboards.json` under `XDG_DATA_HOME`
(`/game/hurrycurry-data`, the backupdir), the best scores per map. It is written (temp file +
rename) when a game ends normally on a listed map without custom options (no `--timer`,
`--hand-count` or bots in the start command). A game being played lives only in memory: a stop
or restart ends it and its score is not recorded. Nothing else (no world, no accounts, no bans).

**Stop.** The server has no signal handler and ends at once on SIGTERM; `start.sh` waits for it
and exits. The whole stop with the backup took under half a second (game exited 228 ms after TERM,
backup 206 ms). The scoreboard is never mid-write on a
stop that matters: a cut write leaves only the `scoreboards.json~` temp file (excluded from the
backup).

## Ready line and player count

`start.sh` runs a manager that connects to the game port with `hurrycurry-info.py` every 30 s:
the WebSocket handshake and the packets the game reads before it joins (`version`,
`server_data`, one `add_player` per player, `set_ingame`). It never joins, so it is not a player.

- Ready: `[bipops] Hurry Curry! server ready: players can join on TCP port 27032 (protocol 13)`,
  printed once the server answers (about 1 s after launch).
- Players: `[bipops] Players online: N`, on a change and every 10 minutes: the players of class
  `chef` in the server's own player list plus the spectators (connections without a player:
  people watching before they press Join, or players the server removed after 60 s without
  input). The spectator count is the server's own `spectator_count` broadcast, minus the probe.
  Computer players (`bot`, also when a remote program joins as one; it has a player, so it is no
  spectator) and customers are not counted.
- Tested with scripted protocol clients that send what the game sends (`join` without a class,
  which the server makes `chef`; `ready`; `keepalive` every second): joins, leaves, a dropped TCP
  connection (counted out at the next poll), a connection that stops sending keepalive (the
  server closes it after about 11 s), spectators, a remote bot, and a game start (players move
  from the lobby to the kitchen and stay counted). The real game client has not joined yet.

The log filter (`hurrycurry-log.awk`) indents server lines starting with `[bipops`, so player
text cannot fake those lines, and drops the probe's own connection lines (from 127.0.0.1).

## Admin and chat commands

There are no admins and no passwords. Every player can use the chat commands: `/start <map>`
(and `-t`, `-c`, `-b` for timer, hands and bots), `/end`, `/reload`, `/ready`, `/scoreboard`,
`/info`, `/book`, `/tutorial`. Starting, ending and reloading a game go to a vote of the players
(unless Skip Voting is on). Maps come only from the server's data folder; no command reads or
writes other files. Cheat commands are compiled out.

## Safety

Anyone with the address can connect. Upstream 3.1.2 does the WebSocket handshake inside its
accept loop with no time limit, so one connection that sends nothing blocks every later join
until it closes (tested: the game port stopped answering with one idle TCP connection open).
`server.patch` (applied in the Dockerfile stage):

- the handshake runs in the connection's own task with a 10 s limit,
- WebSocket messages and frames are capped at 64 KiB (the server ignores text packets of
  8196 bytes and more anyway; tungstenite's default was 64 MiB),
- an `accept()` error is logged and skipped instead of ending the server.

Tested on the patched server: 20 idle connections (joins still answered at once, all dropped
after 10 s), broken JSON (that client is disconnected), a 12 KB message, a 200 MB frame header
(connection closed, memory unchanged at 48 MiB), a 100-character name (refused). The server
stays up and other players are not affected.

The server still exits on a fatal error; `start.sh` starts it again within 2 s and gives up after
5 exits within 10 minutes.

## Resources

Measured on the test host (x86_64), version 3.1.2:

| State | Memory (container) | CPU |
|-------|--------------------|-----|
| Empty server, lobby (paused) | server 27 MiB RSS; container ~45 MiB | server ~0.1% of one core |
| Running game (sushibar), 8 scripted players moving | server 29 MiB RSS; container ~47 MiB | server ~2.5% of one core |

Outbound traffic with 8 scripted players: ~47 kbps per player (they send movement twice a second;
the real game sends it on every input change, so expect more). `docker stats` shows ~8-11% CPU
for the container even when empty; per-process `top` puts the server at the figures above. The
image grows by 5 MB (`/opt/hurrycurry`: server binary and data).

## Docker run example

```bash
docker run -d --name hurrycurry \
  -e BIPOPS_GAMESERVER=hurrycurry \
  -e HURRYCURRY_SERVER_NAME="My Kitchen" \
  -p 27032:27032/tcp \
  -v hurrycurry-data:/game \
  justmiles/bipops:latest
```
