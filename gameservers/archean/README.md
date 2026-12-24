# Archean

This directory contains the configuration and scripts for running an Archean dedicated server using BipOps.

The server is the "Archean Dedicated Server" Steam tool (app 3557220, anonymous SteamCMD). It is a
native Linux binary (`Archean-game/Archean_server`): no Wine and no X server. The install is about
3.6 GB.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=archean \
  -e ARCHEAN_SERVER_NAME="My Archean Server" \
  -e S6_KILL_GRACETIME=10000 \
  -p 8881:8881/udp -p 8881:8881/tcp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players join from the game's launcher: pick the server in the public servers list, or enter
`<host>:8881` directly.

## Required Ports

| Port | Protocol  | Description                                   |
| ---- | --------- | --------------------------------------------- |
| 8881 | UDP + TCP | Game connection (same number on both protocols) |

With `ARCHEAN_PUBLIC=yes` the server registers itself with the Archean server list ("Notifying
Archean API") and advertises its `listen_port`, so the published port must equal `ARCHEAN_PORT`.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

`/game/Archean-data/server/server.ini` is created from `config/server.default.ini` (the file the
server itself writes, build 148) when it is missing. On every start `start.sh` sets only the keys
below; other keys (physics steps, compression, ...) keep whatever the operator set. Without a
server name the server asks for settings on its console and never starts, so the name always has
a default.

| Variable                      | Default                 | server.ini key / effect                                              |
| ----------------------------- | ----------------------- | -------------------------------------------------------------------- |
| `ARCHEAN_SERVER_NAME`         | `BipOps Archean Server` | `server_public_name`: name in the servers list.                      |
| `ARCHEAN_PUBLIC`              | `yes`                   | `server_online`: list the server publicly (`yes`/`no`).              |
| `ARCHEAN_MAX_PLAYERS`         | `16`                    | `max_simultaneous_players`.                                          |
| `ARCHEAN_PASSWORD`            | _(empty)_               | `password` (empty = no password). Never printed to the log.          |
| `ARCHEAN_WORLD`               | `bipops`                | `world`: world to load; created if missing. Characters other than letters, digits, `_` and `-` become `_`. |
| `ARCHEAN_GAME_MODE`           | `adventure`             | `adventure` or `creative`. Passed as `-mode`, which also switches an existing world. |
| `ARCHEAN_PORT`                | `8881`                  | `listen_port` (TCP and UDP).                                         |
| `ARCHEAN_AUTOSAVE_SECONDS`    | `30`                    | `auto_save_interval_seconds`.                                        |
| `ARCHEAN_UPDATES_PER_SECOND`  | `25`                    | `updates_per_second` (server tick rate).                             |
| `ARCHEAN_ADMINS`              | _(unset)_               | Comma-separated player (Steam64) IDs written to `admins.txt`. Only written when set, so a hand-edited file survives restarts. |
| `ARCHEAN_PLAYER_POLL_SECONDS` | `30`                    | How often `start.sh` asks the console for the player list (0 = off; player count then stays 0). |
| `S6_KILL_GRACETIME`           | `3000`                  | s6 grace (ms) before it kills processes on stop. Use `10000` so large worlds finish saving. |

`accept_remote_connections` is always `yes`.

## Files and saves

Everything the server writes lives in `/game/Archean-data/server` (this is the backup directory):

- `server.ini`, `admins.txt`, `blacklist.txt`, per-module settings (`ARCHEAN_*.ini`)
- `worlds/<world>/` with `state.worldstate`, `spawn.ini`, inventories, entities and celestial state

The server autosaves every 30 seconds ("World saved in N ms"). On stop, `start.sh` sends the
console command `kill`, which stops the server and saves the world ("World saved as '<world>'").
The server is started with SIGTERM/SIGINT blocked: it would also save on SIGTERM, but it prints a
crash-style stack trace when it does.

## Console and metrics

`start.sh` feeds the server console from a FIFO. Commands: `help`, `kill`, `save`, `list`, `info`,
`kick <name|id>`, `ban <name|id>`, `setspawn <name|id>`, `give ...`, `timeadd [-]<hours>`.

Archean logs a join line (`Player <name> [ <id> ] connected from <ip>`) but no leave line, so the
player count comes from the console: every 30 seconds `start.sh` sends `list` followed by an
unknown command whose error marks the end of the reply. An `awk` filter removes the reply from the
log and prints `BipOps players online: N` when the count changes and every 10 minutes, which
svc-metrics reads (`logregex` `count_pattern`). Each listed player is an indented line under
`Connected players:`; with nobody online the reply is `No player connected`. The ready signal is
`Server started`.
