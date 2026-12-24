# Turbo Sliders Unlimited

This directory contains the configuration and scripts for running a Turbo Sliders Unlimited
dedicated server using BipOps.

The server is the native Linux build (Unity, headless) from the anonymous SteamCMD app 1815810.
The game itself is app 1478340. Upstream docs: https://www.turbosliders.com/help/dedicated-servers
and `README_server.txt` in the install folder.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=turbosliders \
  -e S6_KILL_GRACETIME=10000 \
  -e TSU_SERVER_NAME="My TSU Server" \
  -e TSU_ADMINS=76561197960287930 \
  -p 7755:7755/udp \
  -p 7756:7756/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players find the server in the in-game server list, or join directly with the host address and
port 7755.

## Required Ports

| Port | Protocol | Description                                                  |
| ---- | -------- | ------------------------------------------------------------ |
| 7755 | UDP      | Game connection (`TSU_PORT`)                                 |
| 7756 | UDP      | Steam query / server list, answers A2S (`TSU_QUERY_PORT`)    |

Publish both ports with the same number outside as inside: the server advertises its game port
through the query port, and the server list only works when the query port is reachable.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

| Variable          | Default         | Description                                                                 |
| ----------------- | --------------- | --------------------------------------------------------------------------- |
| `TSU_SERVER_NAME` | `BipOps Server` | Server name. The game allows 16 characters; longer names are cut.           |
| `TSU_INFO`        | _(empty)_       | Info text shown in the server list (name + info at most 63 bytes).          |
| `TSU_MAX_PLAYERS` | `20`            | Player slots, 1 to 20.                                                      |
| `TSU_PASSWORD`    | _(empty)_       | Join password. Empty means no password.                                     |
| `TSU_ADMINS`      | _(empty)_       | Comma-separated SteamID64s added as remote admins (never removed by this).  |
| `TSU_PUBLIC`      | `true`          | `true` lists the server publicly (`-public`), `false` hides it (`-hidden`). |
| `TSU_SETUP`       | `default`       | Setup script `config/Scripts/setup.<name>.src` run at every session init.   |
| `TSU_PORT`        | `7755`          | Game port.                                                                  |
| `TSU_QUERY_PORT`  | `7756`          | Query port.                                                                 |
| `TSU_PUBLIC_IP`   | _(empty)_       | Public IP to advertise (`host.connection.publicIP`). Empty keeps the file's value. |
| `TSU_EXTRA_ARGS`  | _(empty)_       | Extra command-line arguments, split on spaces.                              |

## Settings and Data

All settings and content live in `/game/config` (the backup directory):

- `game.json` holds the host settings and everything admins change in game. On every start
  `start.sh` merges only the managed keys into it (`host.serverName`, `info`, `maxPlayers`,
  `password`, `passwordRequired`, `remoteAdmins`, and `host.connection.method`/`publicPort`/
  `publicIP`) and keeps the rest. The file starts with a UTF-8 BOM, which is stripped before
  `jq` parses it. If the file is not valid JSON it is copied to `game.json.invalid` and the
  server starts from defaults.
- Custom tracks and vehicles go in `Levels/` and `Vehicles/`; admins can also upload them from
  the game client at session init. Setup scripts go in `Scripts/`.
- The game's own logs are moved to `/game/tsu-logs` (`config/Logs` is a symlink), so backups and
  restores skip them. The 10 newest logs are kept. Unity's stdout (engine noise) goes to
  `/game/tsu-logs/stdout.log` and its tail is printed if the server fails.

The password is written to `game.json`, never passed on the command line, and any log line
containing `password` is masked.

## Stopping and Exit Codes

Killing the server leaves players waiting for a timeout, so `start.sh` stops it with `/quit`:
it writes `/game/autorun.src`, which the server picks up within about 5 seconds and runs as an
admin. Unity exits at once on SIGTERM (an inherited ignore does not survive), so the server
starts with TERM/INT blocked. When s6 has already sent TERM to every process, the pending signal
makes the process crash in its last teardown step, after it has aborted the session, closed the
host and saved `game.json`; only `exitReason.rsn` and the "Log ended" line are missing.

The whole stop takes about 5 seconds, longer than s6's default 3 second KILL grace, so run the
container with `S6_KILL_GRACETIME=10000`.

Exit codes from admin commands: `/quit` (0), `/quit /restart` (221), `/quit /upgrade` (222) and
a finished session with `restartSession` off (224) relaunch the server in the same container.
Game updates are installed by SteamCMD on every container start, so restart the server from
BipOps to upgrade. Any other exit code stops the container.

## Metrics

`strategy: a2s` on the query port: the server answers A2S_INFO without a challenge and reports
the live player count. Ready is the A2S reply or the log line `Host created, listening to port`.
