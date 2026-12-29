# Cubic Odyssey

Cubic Odyssey Dedicated Server (Steam app 3858450, anonymous SteamCMD, free, about 1.1 GB, Windows
only, run under distro Wine 9.0 with no display). The game itself is Steam app 3400000. Checked on
2026-12-29 (JUST-66): the install is the full server (`server/CubicOdysseyServer.exe`, 21 MB, plus
`data/`, 1 GB), version `v1.4.2.2.DEV` built Dec 21 2026, Steam build 27574003 (public branch,
updated 2026-12-21). The depot holds no Linux server (only `steamclient*.dll` and the Windows
`server/`; the app's Linux depot 1006 is the Steamworks redistributable).

## Run

```sh
docker run -d --name cubicodyssey \
  -e BIPOPS_GAMESERVER=cubicodyssey \
  -e CUBICODYSSEY_SERVER_NAME="My Cubic Odyssey Server" \
  -p 27001:27001/udp \
  -v cubicodyssey-game:/game -v cubicodyssey-backups:/backups \
  justmiles/bipops
```

## Joining

The server joins Epic Online Services (EOS) with an anonymous device id (no account or key of ours
is needed), creates a lobby and prints its connection key in the log, again every 30 seconds:

```
-----------------------------
 Lobby Key: DS-AOHIRD
-----------------------------
```

Players type that key in the game to join. The console command `key` prints it too. The key is
not tied to the server, its volume or its container: each start takes the first key in a fixed
sequence that no running lobby holds. Checked 2026-12-29 (JUST-66) with two servers running at once
on one host (own containers, volumes, names, ports 27001/27002, worlds and modes): the first to start
got `DS-AOHIRD`, the second `DS-AHHIRD`, and both lobbies stayed up for 11 minutes with no EOS or
lobby errors. Recreating a container on the same volume kept its key while the other server stayed
up, but after stopping the first server the second one, recreated, took `DS-AOHIRD`, and the first
one, restarted, then got `DS-AHHIRD`. The key did not change with the world, seed, mode, name, Wine
prefix, host name or MAC address. The EOS device id is not kept between starts (`DeviceId access
credentials not found` at every start), and keeping it would not pin the key. So two running servers
never share a key, but a server's key can change at any restart, and `[EOS] Lobby recreated - new
lobby key: %s` also changes it when EOS loses the lobby: read the current key from the log after
every start. The server is also listed by name in the game's server list (`privateServer FALSE`).

Not yet seen with a real client (JUST-66): a player joining, the password prompt, the server name in
the list. Reports say that joining by key skips the password prompt and then fails with "wrong
password"; if so, join a passworded server from the list.

## Ports

| Port      | Variable            | Purpose |
| --------- | ------------------- | ------- |
| 27001/udp | `CUBICODYSSEY_PORT` | EOS peer-to-peer game traffic (`startingPort`/`endingPort`, `-Port`/`-MaxPort`) |

Game traffic is EOS peer-to-peer: players reach the server through EOS signaling, then over UDP
(ICE hole punching), or through Epic's relays when that fails. The server binds no UDP socket until
a player connects (checked in `/proc/net/udp` for 30+ minutes with nobody on; only TCP 443 to EOS),
so the readiness gate cannot check a port. One port is set (`startingPort` = `endingPort`); keep it
the same inside and outside, since the address EOS learns is the one the host NAT gives. Each server
on a host needs its own port. The container sees only `lo` and `eth0`, so the "one socket per
network card" problem reported on hosts with many adapters does not apply.

## Settings

`start.sh` writes `config/server_config.txt` at every start and passes the slots and mode on the
command line. The server reads the file at every start (no reinstall needed: a changed seed and
mode showed up in the next new world's save) and never rewrites it.

| Variable | Default | Key / flag | Description |
| -------- | ------- | ---------- | ----------- |
| `CUBICODYSSEY_SERVER_NAME` | `BipOps Cubic Odyssey` | `serverName` | Name in the server list (up to 63 characters; quotes and backslashes are dropped) |
| `CUBICODYSSEY_SERVER_PASSWORD` | _(empty)_ | `serverPassword` | Join password; empty for none. Never on the command line or in the log |
| `CUBICODYSSEY_MAX_PLAYERS` | `48` | `maxPlayers`, `-MaxNumPlayers` | Player slots, 1-48 (48 is the server manual's default) |
| `CUBICODYSSEY_GAME_MODE` | `adventure` | `-Gamemode` | `adventure` or `creative`. Applies at every start, to an existing world too |
| `CUBICODYSSEY_GALAXY_SEED` | `0` | `galaxySeed` | Galaxy seed for a NEW world (0 = random). An existing world keeps its galaxy; to use a new seed, start a new world |
| `CUBICODYSSEY_PORT` | `27001` | `startingPort`, `endingPort` | UDP port (see Ports) |

Fixed: `allowRelaying TRUE` (players whose NAT defeats the direct path still connect through Epic's
relays; the server is behind the host's NAT itself), `privateServer FALSE`, `enableLogging FALSE`
(the console output is the log; the server still writes a short `server/logs/client_log_*.txt`, the
last five are kept), `enableCrashDumps FALSE`, and the stock `m_difficulty` block (all scales 1).

How each was checked: the seed and mode are in the galaxy save (`save_server/0/0/93_sv_state.sav`,
4-byte length + zstd; decompressed, byte 59 is the mode, 1 adventure, 2 creative, and offset 70 the
seed as an unsigned integer): seed 12345 creative, 777 adventure, and 0 adventure each came out as set,
and a restart of the 777 world with seed 999 and creative kept 777 and switched to creative. The name,
password and slots are not echoed anywhere the container can read (no log line, console reply or
query port; the lobby attributes need an EOS client), so they are checked only by a real client.

## Console

`start.sh` runs the server on a pty (`pty-run.py`; on a pipe the server's output is block-buffered
for minutes) and feeds its console from the FIFO `/tmp/cubicodyssey-console`:

```sh
docker exec -u bipops <container> bash -c 'printf "list players\r\n" > /tmp/cubicodyssey-console'
```

Commands (`help`): `quit` (save and shut down), `save`, `list players` (prints `Players N`), `key`.

## Saves, stop and backups

The world lives in `save_server/` in the install (`meta`, `93_stats`, `93_blueprints`, the galaxy in
`0/0/`, one file per player), each with a `.bkp` of the previous version. The server does not create
`save_server/0/0` itself: without it every galaxy save fails (`Save NOT promoted (temp write failed):
0\0\93_sv_state.tmp`), so `start.sh` creates it. It autosaves every 60 seconds.

A stop types `quit` on the console: the save files are written within half a second, EOS shuts
down (`[EOS SDK] Shutdown Complete`) within about a second, and `start.sh` then ends the lingering
Wine process. A whole `docker stop` with the stop backup took 2.7 s. SIGTERM would kill the server
without a save, so the server and `pty-run.py` ignore TERM and HUP. A stop loses nothing that the
server saves; whether `quit` also writes each player's file was not checked without a player.

## Players and readiness

svc-metrics runs in ready-only mode (`strategy: none`): the phase turns `ready` at the first
`Lobby Key: DS-` line, without `server_ready`, so idle shutoff stays off. The binary has the log
lines `Player joined: %s` and `Player disconnected: %s`, and `list players` prints `Players 0`, but
no join has been seen yet. Once a real join log exists, a `logregex` block on those lines can
report the count.

## Resources

With nobody on (galaxy seed 0, adventure): 665-690 MB of memory, flat over a 35-minute idle run
(no exit, no lobby loss, the same key throughout), and about 0.03-0.15 of one CPU. Use with players
on was not measured.

A backup and a restore through the svc-metrics API were checked by corrupting the live galaxy save and
`meta.sav`: the restore (4.4 s) stopped the server with `quit`, put the snapshot back, and the
relaunched server loaded the world without the "fresh start" fallback that a broken or new world logs.
