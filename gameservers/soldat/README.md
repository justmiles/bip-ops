# Soldat

Dedicated server for [Soldat](https://store.steampowered.com/app/638490/Soldat/), the 2D side-view
shooter. The server is Steam app 638500, installed anonymously with SteamCMD (~56 MB, one depot
with both the Windows and the Linux build). `soldatserver` is a native 32-bit Linux binary
(FreePascal) and runs on the image's i386 libc. Tested 2026-12-29 on build 5004116: server
`2.8.2`, game version `1.7.1`, the version the Steam client (app 638490) plays. OpenSoldat (1.8,
`server.cfg`) is a different program and is not used.

No account or key of ours is needed: the server logs on to Steam anonymously (`[STEAM] Connected
to Steam`, VAC on) and checks each player's Steam ticket. This build has no BattlEye.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `SOLDAT_PORT` | `23073` | Game port: UDP game traffic and TCP remote admin. The file server is always this port + 10 (TCP) |
| `SOLDAT_SERVER_NAME` | `BipOps Soldat Server` | `Server_Name`; the game cuts it at 24 characters |
| `SOLDAT_PASSWORD` | (empty) | `Game_Password`, up to 32 characters; empty means anyone can join |
| `SOLDAT_ADMIN_PASSWORD` | (empty) | `Admin_Password`, 8-32 characters. Empty or shorter: a random password per launch (no in-game admin) |
| `SOLDAT_GAMEMODE` | `ctf` | `dm` Deathmatch, `pm` Pointmatch, `tm` Teammatch, `ctf` Capture the Flag, `rm` Rambomatch, `inf` Infiltration, `htf` Hold the Flag |
| `SOLDAT_SCORE_LIMIT` | `0` | Score limit for the mode (kills, points, captures); `0` uses the stock limit (DM/PM/RM 30, TM 60, CTF 10, INF 90, HTF 80) |
| `SOLDAT_TIME_LIMIT` | `10` | Minutes per map, 1-120 |
| `SOLDAT_MAXPLAYERS` | `16` | Player slots, 2-32 (`0` means 16) |
| `SOLDAT_BOTS` | `0` | Bots, 0-31, at most slots - 1. Split over alpha and bravo in team modes |
| `SOLDAT_REALISTIC` | `false` | Realistic mode (`weapons_realistic.ini`, no HUD aids) |
| `SOLDAT_SURVIVAL` | `false` | Survival mode (no respawn until the round ends) |
| `SOLDAT_PUBLIC` | `true` | `Lobby_Register`: list the server in the game's lobby (server browser) |
| `SOLDAT_MAPS` | (empty) | Comma-separated map names (`ctf_Ash, ctf_Cobra`); unknown names are dropped. Empty: every stock map made for the mode, shuffled |

`start.sh` writes `soldat.ini` (all stock keys, in the stock order) and `mapslist.txt` at every
start: the server always reads `/game/soldat.ini` (its `-c` option is ignored) and a Steam update
puts the stock files back. Every value is one line: control characters are dropped, so a name or
password cannot start a new key. Checked with the name `Bob's "Test"; x=1 [NETWORK] Port=1` and
`BipOps Test #83` (shown unchanged by the server and the lobby, cut at 24 characters, port
unchanged) and with the password `p=w;rd #1 "q"` and admin password `Adm1n=Pass;word` (the admin
login with it works).

Stock maps per mode: 29 unprefixed maps (DM, PM, TM, RM), 32 `ctf_`, 19 `htf_` and 17 `inf_`.
Bots: `Random_Bots` (no suffix) adds nothing on this build, so `start.sh` puts free-for-all bots in
`Random_Bots_1` and team bots in `Random_Bots_1`/`_2`.

Checked on the running server: mode, map, score limit, time limit and slots with `REFRESHX` on
the admin port; name, password (`Private`), realistic, survival, slots, bots and the listing
itself in the lobby's public list (`https://api.soldat.pl/v0/servers`). Not offered, because they
only show to a game client: friendly fire, greeting messages, bot difficulty, weapons, bonuses.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 23073 | UDP | Game (`SOLDAT_PORT`) |
| 23073 | TCP | Remote admin (Soldat Admin protocol, password login) |
| 23083 | TCP | File server (map downloads), always game port + 10 |

The server registers with the lobby (`Registering server @ 5.75.213.1`), which lists it with the
public IP it sees and the port from `soldat.ini`, so the outside game port must be the same number
as inside, and so must the file port (game + 10). Two servers on one host need different numbers.

The admin port takes a password login from any address and has no lockout (three wrong
passwords from another host in a row, then the right one, all answered). The platform publishes
TCP and UDP for a port, so it is reachable from outside: that is why the admin password is never
short or empty (a random 24-character one when none is set).

## Admin

In the game, open the console and type `/adminlog <admin password>` (the server answers with
`<name> added to Game Admins via Request Password`; a string in the binary, not yet seen with a
real client). Remote admin with the Soldat Admin program:
`<address>:<game port>` and the admin password. Bans (`/ban`, `/banip`) and admin IPs (`/admip`)
are written to `banned.txt`, `bannedhw.txt` and `remote.txt`, which `start.sh` keeps in
`/game/bipops-data`.

## Player count and readiness

Ready line: `[STEAM] Connected to Steam`, printed 1-2 s after launch, after the map is loaded, the
UDP socket and the file server are up and the lobby registration started. `[*] Done` comes before
the map loads and the port binds, so it is not used.

The server prints no join line for bots. `start.sh` asks the admin port for `REFRESHX` every 30 s
and prints `[bipops] Players online: N` when N changes (and every 10 minutes): N counts slots with
a team (255 is a free slot) and a player IP, since bots have IP 0.0.0.0 (checked with
`Random_Bots_*` and `/addbot`). `metrics.strategy` stays `none` until a real client has joined and
shown N >= 1; then switch to the `logregex` block already in `.bip-ops.yaml`.

`REFRESHX` reply after `REFRESHX\r\n`: 32 names (`string[24]`, 25 bytes each), 32 HWIDs (12 bytes),
team per slot at byte 1184, kills, caps, deaths, ping, number, then the IPv4 per slot at byte 1536,
positions, flags, team scores, map name at 1944 (`string[16]`), time limit and time left (ticks,
60 per second), score limit, game style, max players, max spectators.

## Logs

The server's output goes through a pty (`/gameservers/_shared/pty-run.py`): on a pipe FreePascal
flushes only full 256-byte buffers, and the ready line came 45 s late. Both passwords are masked
(`mask-secrets`), and so is a password changed from the admin console. The connect and disconnect
lines of the local player-count poll are dropped. The server also writes daily logs under
`/game/logs`; `start.sh` deletes those older than two days, and they are not backed up.

## Backup, stop and restore

`backupdir` is `/game/bipops-data` (the ban and admin IP lists, a few hundred bytes): a match keeps
nothing else across a restart. `start.sh` copies the lists into `/game` before each launch and
back every 30 s and at stop. The server exits on TERM (`Signal received, shutting down`) in under
1 s; the whole stop with the stop backup took 1.1 s. A restore through the API brought a removed
ban back and the server was ready again about 2 s later.

## Resources

Measured on build 5004116: `soldatserver` 25-30 MB RSS. The whole container used 41-79 MiB and
1-10% of one CPU with nobody on (32 slots, 33 minutes, no exit), and 44 MiB with about 20% of one
CPU with 31 bots in CTF. A clean install from an empty volume was ready in 69-73 s (three times,
15 MB/s write cap).

## Example

```sh
docker run -d --name soldat \
  -e BIPOPS_GAMESERVER=soldat \
  -e SOLDAT_SERVER_NAME="My Soldat" \
  -e SOLDAT_ADMIN_PASSWORD="change-me-please" \
  -e SOLDAT_GAMEMODE=ctf -e SOLDAT_BOTS=4 \
  -p 23073:23073/udp -p 23073:23073/tcp -p 23083:23083/tcp \
  -v soldat-game:/game -v soldat-backups:/backups \
  justmiles/bipops:latest
```
