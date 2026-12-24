# American Truck Simulator

This directory contains the configuration and scripts for running an American Truck Simulator
dedicated server using BipOps.

The server is the "American Truck Simulator Dedicated Server" Steam tool (app 2239530,
anonymous SteamCMD), a native Linux build (`bin/linux_x64/amtrucks_server`). No Wine and no X
server. The install is about 1.4 GB. Tested on server version 1.62.0.0s (Steam build 26228040).
Clients must run the same game version, so the server updates on every start.

Official guide: <https://modding.scssoft.com/wiki/Documentation/Tools/Dedicated_Server>

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=americantrucksimulator \
  -e ATS_SERVER_NAME="My Trucking Server" \
  -p 27015:27015/udp -p 27015:27015/tcp \
  -p 27016:27016/udp -p 27016:27016/tcp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

## Joining

Players join from **Convoy** in the game (version must match the server):

- Open the dedicated server list and search for the server name, or
- type the **search id** into the search field. The server prints it at start:
  `[MP] Session search id: 90300488830471168/101`. Use the part before the slash.

Without a logon token the server logs on anonymously and gets a new search id on every start.

## Required Ports

| Port  | Protocol | Variable         | Description                                                    |
| ----- | -------- | ---------------- | -------------------------------------------------------------- |
| 27015 | TCP+UDP  | `ATS_PORT`       | `connection_dedicated_port`. Advertised in A2S as the game port. |
| 27016 | TCP+UDP  | `ATS_QUERY_PORT` | `query_dedicated_port`. Steam game server socket; answers A2S.  |

Publish both with the same external and internal numbers. In tests the server bound only the query
port (UDP) plus a random Steam networking port; the connection port is still advertised, so map it.
SCS says the query port must be 27015-27020 only for LAN games. The virtual ports (100 and 101) are
not network ports.

## Volume Mounts

| Host Path        | Container Path | Description                                  |
| ---------------- | -------------- | -------------------------------------------- |
| /path/to/game    | /game          | Server install and the server home directory |
| /path/to/backups | /backups       | rsnapshot backups                            |

## Files

The server home is `/game/ats-data` (the backup directory). The server only uses
`$XDG_DATA_HOME/American Truck Simulator` on Linux (`-homedir` is ignored), so `start.sh` points
that at `/game/ats-data` with a symlink to keep spaces out of the backup path.

| File                   | Purpose                                                               |
| ---------------------- | --------------------------------------------------------------------- |
| `server_config.sii`    | Session settings. Rendered from the variables below on every start.   |
| `server_packages.sii`  | Map, DLC and mod list. Kept across restarts.                          |
| `server_packages.dat`  | Map data that goes with `server_packages.sii`. Kept across restarts.  |
| `server.log.txt`       | The server's log, followed to stdout (rewritten on every start).      |

### Map files (server_packages)

The server cannot run without `server_packages.sii` and `server_packages.dat`, and they can only be
exported from a full game client. A default set ships in `server_packages/`: the base map
(`/map/usa.mbd`) with the free Nevada and Arizona DLC and no mods. It comes from the Pelican egg
repo (pelican-eggs/games-steamcmd, MIT, exported December 2022) and still loads on server 1.62.
Players who own other map DLC (Texas, Oregon and so on) or want mods need their own export:

1. In the game's `config.cfg` (in the game's documents folder) set `uset g_console "1"`.
2. Start the game, load a profile and drive (a map must be loaded).
3. Press `~` and run `export_server_packages`.
4. The game writes `server_packages.sii` and `server_packages.dat` next to `config.cfg`.

To use them, put both files (at any depth) in a `.zip` or `.tar.gz` and set
`ATS_SERVER_PACKAGES_URL` to a direct download link. The server downloads it once per URL value
and keeps the files; a failed download keeps the current files and logs an error. Set the
variable to `default` to go back to the bundled files. A restored backup also restores them.

## Environment Variables

| Variable                           | Default                                  | Description |
| ---------------------------------- | ---------------------------------------- | ----------- |
| `ATS_SERVER_NAME`                  | `BipOps American Truck Simulator Server` | `lobby_name` (max 63 characters; double quotes are removed) |
| `ATS_DESCRIPTION`                  | _(empty)_                                | `description` (max 63) |
| `ATS_WELCOME_MESSAGE`              | _(empty)_                                | `welcome_message` (max 127) |
| `ATS_PASSWORD`                     | _(empty)_                                | Session password (max 63). Masked in the log. |
| `ATS_MAX_PLAYERS`                  | `8`                                      | 1-8; the server's limit is 8 |
| `ATS_LOGON_TOKEN`                  | _(empty)_                                | Optional Steam game server token for a fixed search id. Create it at <https://steamcommunity.com/dev/managegameservers> for app **270880** (the game, not the server). Masked in the log. If Steam rejects it, the server restarts without it and logs an error. |
| `ATS_MODERATORS`                   | _(empty)_                                | Comma-separated SteamID64s promoted to moderator on join (`moderator_list`) |
| `ATS_SERVER_PACKAGES_URL`          | _(empty)_                                | Link to a `.zip`/`.tar.gz` with your own map files, or `default` |
| `ATS_PORT`                         | `27015`                                  | `connection_dedicated_port` |
| `ATS_QUERY_PORT`                   | `27016`                                  | `query_dedicated_port` |
| `ATS_PLAYER_DAMAGE`                | `true`                                   | Players can damage each other |
| `ATS_TRAFFIC`                      | `true`                                   | AI traffic |
| `ATS_HIDE_IN_COMPANY`              | `false`                                  | Hide other players inside company areas |
| `ATS_HIDE_COLLIDING`               | `true`                                   | Hide a colliding vehicle after a teleport |
| `ATS_FORCE_SPEED_LIMITER`          | `false`                                  | Force the speed limiter on |
| `ATS_MODS_OPTIONING`               | `false`                                  | Let mods marked optional really be optional |
| `ATS_TIMEZONES`                    | `0`                                      | Time zones, 0-2 |
| `ATS_SERVICE_NO_COLLISION`         | `false`                                  | No collisions at service areas |
| `ATS_IN_MENU_GHOSTING`             | `false`                                  | No collisions while a player is in the menu |
| `ATS_NAME_TAGS`                    | `true`                                   | Show player name tags |
| `ATS_MAX_VEHICLES_TOTAL`           | `100`                                    | `max_vehicles_total` |
| `ATS_MAX_AI_VEHICLES_PLAYER`       | `50`                                     | `max_ai_vehicles_player` |
| `ATS_MAX_AI_VEHICLES_PLAYER_SPAWN` | `50`                                     | `max_ai_vehicles_player_spawn` |

## Metrics

- Players: A2S on the query port (`Players: 0/8`, GameID 270880).
- Ready: `[MP] Session running.` in the log.
- The server also logs `[MP] State: running;  Time: ...;  Players: N` every 3 minutes.

## Notes

- There is no world to save: progress lives in each player's own profile. The server exits cleanly
  on SIGTERM in about a second.
- Idle it uses about 240 MB of memory and a few percent of one CPU.
- The server prints hundreds of harmless data warnings at start (missing cargo icons, dangling
  prefab pointers) and dumps its cvars; `start.sh` drops those lines from the log stream. The two
  `tire_smoke` errors that remain are harmless too.
- Euro Truck Simulator 2 uses the same server. `scs-server.sh` holds the shared launcher; a new
  game only needs its own `start.sh`, `.bip-ops.yaml`, config template and default map files.
