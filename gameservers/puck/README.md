# Puck

This directory contains the configuration and scripts for running a Puck dedicated server using
BipOps.

The server is the native Linux build (Unity, headless) from the anonymous SteamCMD app 3481440,
started through the game's own `start_server.sh`. Community guide:
https://codionca.github.io/PuckGuide (the Pelican egg describes an older build with
`server_configuration.json` and ports 7777/7778; current builds use the layout below).

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=puck \
  -e PUCK_SERVER_NAME="My Puck Server" \
  -e PUCK_ADMIN_STEAM_IDS=76561197960287930 \
  -p 30609:30609/udp \
  -p 30609:30609/tcp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players find the server in the in-game **Server Browser** (when `PUCK_PUBLIC=true`).

## Required Ports

| Port  | Protocol | Description                                           |
| ----- | -------- | ----------------------------------------------------- |
| 30609 | UDP      | Gameplay (`PUCK_PORT`)                                |
| 30609 | TCP      | Server browser ping / preview (same port, `PUCK_PORT`) |

The server registers with Puck's backend using its configured port, and the backend takes the
address from the connection. Publish the port with the same number outside as inside, on both
TCP and UDP. The server also tries uPnP; the log lines about it are harmless.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

| Variable               | Default              | Description                                                                 |
| ---------------------- | -------------------- | --------------------------------------------------------------------------- |
| `PUCK_SERVER_NAME`     | `BipOps Puck Server` | Name shown in the server browser (Unity rich text works).                   |
| `PUCK_MAX_PLAYERS`     | `12`                 | Player slots (at least 2).                                                  |
| `PUCK_PASSWORD`        | _(empty)_            | Join password. Empty means no password. Never written to the log.           |
| `PUCK_PUBLIC`          | `true`               | List the server in the in-game server browser.                              |
| `PUCK_GAME_MODE`       | `public`             | `public` or `competitive` (team assignments in `competitive_game_mode_config.json`). |
| `PUCK_TICK_RATE`       | `200`                | Server tick rate. Higher is smoother and costs more CPU.                    |
| `PUCK_VOIP`            | `false`              | Enable in-game voice chat.                                                  |
| `PUCK_USE_WHITELIST`   | `false`              | Only let players in `whitelisted_steam_ids.json` join.                      |
| `PUCK_ADMIN_STEAM_IDS` | _(empty)_            | Comma-separated SteamID64s added to `admin_steam_ids.json` (never removed by this). |
| `PUCK_MODS`            | _(empty)_            | Comma-separated Steam Workshop IDs added to `mods` and enabled.             |
| `PUCK_PORT`            | `30609`              | Game port (UDP + TCP).                                                      |

## Files

Everything that must survive a restart is in `/game/puck-data`, which is also the backup folder:

| File                                | Contents                                                              |
| ----------------------------------- | --------------------------------------------------------------------- |
| `server_config.json`                | Settings. The keys above are set from the environment at every start; other keys (`level`, `approvalTimeout`, keys from newer builds) are kept. |
| `public_game_mode_config.json`      | Public mode phase durations, spawn delay, periods.                    |
| `competitive_game_mode_config.json` | The same plus `teamAssignments` (`{"Blue": [...], "Red": [...]}`).    |
| `admin_steam_ids.json`              | JSON array of admin SteamID64 strings.                                |
| `banned_steam_ids.json`             | JSON array of banned SteamID64 strings.                               |
| `banned_ip_addresses.json`          | JSON array of banned IP addresses.                                    |
| `whitelisted_steam_ids.json`        | JSON array of whitelisted SteamID64 strings.                          |

The game saves these lists itself whenever they change (for example a ban from the game) and
reloads them when they are edited, so nothing is lost on stop. SteamCMD validate only touches
depot files, so updates never reset them. Logs go to `/game/puck-logs` (not backed up).
Matches are not persistent.

## Metrics

Puck lists servers through its own backend, not Steam, so there is no A2S query and no RCON.
The server logs the connected count on every join and leave
(`Client connected (1) 1/12`, `Client disconnected (1) 0/12`), which `svc-metrics` reads with a
`count_pattern`. The ready signal is the log line `... is ready to accept clients on <ip>:<port>!`.

## Resource Use

Measured on build B1692 at the default tick rate with no players: about 250 MB of memory and
under 5% of one CPU core. The community guide gives about 300 MB per server.
