# Squad 44 Server

Native Linux dedicated server for Squad 44 (formerly Post Scriptum), Unreal Engine 4.27.
Installed with anonymous SteamCMD (app `746200`, about 33 GB). Clients use app `736220`.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=squad44 \
  -e SQUAD44_SERVER_NAME="BipOps Squad 44 Server" \
  -e SQUAD44_MAX_PLAYERS=80 \
  -e SQUAD44_ADMINS=76561198000000000 \
  -p 7787:7787/udp \
  -p 27165:27165/udp \
  -v /path/to/squad44/game:/game \
  -v /path/to/squad44/backups:/backups \
  justmiles/bipops
```

## Ports

| Port  | Protocol | Variable             | Description                                                   |
| ----- | -------- | -------------------- | ------------------------------------------------------------- |
| 7787  | UDP      | `SQUAD44_PORT`       | Game port (`Port=`), advertised to clients in the A2S reply   |
| 27165 | UDP      | `SQUAD44_QUERY_PORT` | Steam query and Steam game-server socket (`QueryPort=`)       |
| 21114 | TCP      | `SQUAD44_RCON_PORT`  | RCON, only when `SQUAD44_RCON_PASSWORD` is set. Keep private. |

The game uses UE's `SteamNetDriver`: the log says it is "listening on port 7787" (and a beacon
on 15000), but those are Steam sockets, not kernel UDP sockets. Only the query port (27165) is
bound in the container (tested 2026-12-24, build 21989442). Publish both 7787 and 27165 on the
same external numbers: Steam advertises the game port, and players find the server through the
Steam server browser. Nothing binds the "+1" ports some community images publish.

## Environment Variables

### Launch

| Variable                  | Default  | Description                                                                 |
| ------------------------- | -------- | --------------------------------------------------------------------------- |
| `SQUAD44_PORT`            | `7787`   | Game port                                                                   |
| `SQUAD44_QUERY_PORT`      | `27165`  | Steam query port                                                            |
| `SQUAD44_MAX_PLAYERS`     | `80`     | Player cap. Written to `Server.cfg` and passed as `FIXEDMAXPLAYERS`         |
| `SQUAD44_RCON_PASSWORD`   | _(empty)_| Enables RCON on `SQUAD44_RCON_PORT`. Masked in the log                      |
| `SQUAD44_RCON_PORT`       | `21114`  | RCON port (TCP)                                                             |
| `SQUAD44_MAP_ROTATION`    | _(empty)_| Comma-separated layer names (e.g. `Driel Offensive 01,Foy RAAS`). Replaces `MapRotation.cfg`. Empty keeps the current file |
| `SQUAD44_RANDOM_ROTATION` | `ALWAYS` | `RANDOM=` launch option: `ALWAYS`, `FIRST` or `NONE` (play the rotation in order) |
| `SQUAD44_EXTRA_ARGS`      | _(empty)_| Extra launch arguments                                                      |

### Server.cfg

| Variable                                   | Default                  | Setting                         |
| ------------------------------------------ | ------------------------ | ------------------------------- |
| `SQUAD44_SERVER_NAME`                      | `BipOps Squad 44 Server` | `ServerName`                    |
| `SQUAD44_RESERVED_SLOTS`                   | `0`                      | `NumReservedSlots`              |
| `SQUAD44_ADVERTISE`                        | `true`                   | `ShouldAdvertise` (server browser) |
| `SQUAD44_PREVENT_TEAM_CHANGE_IF_UNBALANCED`| `true`                   | `PreventTeamChangeIfUnbalanced` |
| `SQUAD44_TEAM_DIFF`                        | `2`                      | `NumPlayersDiffForTeamChanges`  |
| `SQUAD44_ALLOW_TEAM_CHANGES`               | `true`                   | `AllowTeamChanges`              |
| `SQUAD44_ENFORCE_TEAM_BALANCE`             | `true`                   | `EnforceTeamBalance`            |
| `SQUAD44_REJOIN_SQUAD_DELAY`               | `180`                    | `RejoinSquadDelayAfterKick` (s) |
| `SQUAD44_SERVER_MESSAGE_INTERVAL`          | `300`                    | `ServerMessageInterval` (s)     |
| `SQUAD44_TK_AUTO_KICK`                     | `true`                   | `TKAutoKickEnabled`             |
| `SQUAD44_TK_BAN_TIME`                      | `3600`                   | `AutoTKBanTime` (s)             |

`MapVoting`, `RecordDemos` and `AllowDevProfiling` are always `false`.

### Admins and MOTD

| Variable                    | Default                                | Description |
| --------------------------- | -------------------------------------- | ----------- |
| `SQUAD44_ADMINS`            | _(empty)_                              | Comma-separated SteamID64 values, each optionally `<id>:<Group>` (`Admin`, `Moderator`, `Whitelist`). Default group `Admin` |
| `SQUAD44_ADMIN_PERMISSIONS` | all but `cheat`, `debug`, `featuretest`, `demos`, `private`, `startvote` | Permission list of the `Admin` group |
| `SQUAD44_MOTD`              | `Welcome to a BipOps Squad 44 server!` | Message of the day (`MOTD.cfg`) |

`Server.cfg`, `MOTD.cfg` and `Admins.cfg` are rendered on every start, so edit them through the
variables above. Hand edits to those three files are overwritten.

## Config, stop and backups

- Matches are not persistent; there is no world to save. What survives a restart is
  `/game/PostScriptum/ServerConfig`, which is the backup directory: `Bans.cfg` (written by the
  game), `Admins.cfg`, `MapRotation.cfg`, `MOTD.cfg`, `ServerMessages.cfg`, `CustomOptions.cfg`.
- `steamcmd app_update ... validate` does not reset the `ServerConfig/*.cfg` files (tested: an
  added ban, admin and rotation survived a validate and a second boot).
- The server handles SIGTERM with a normal UE shutdown. It takes longer than s6's 3 second grace
  and is then killed, which loses nothing.
- The server also downloads Offworld's global admin and ban lists on start
  (`RemoteAdminListHosts.cfg`, `RemoteBanListHosts.cfg`).

## Metrics

`strategy: a2s` on the query port: A2S_INFO answers without a challenge and reports the player
count and the `FIXEDMAXPLAYERS` cap. The ready log line is
`LogLoad: (Engine Initialization) Total time: ...`, about 30-60 seconds after launch.

## Notes

- Measured idle (one map loaded, no players): about 2.9 GiB RSS and 0.15-0.2 vCPU. Full matches
  need much more (Offworld recommends 8+ GB and a fast core for 80-100 players).
- The game logs many harmless asset warnings on a headless server (`GetSocketByName ... No
  SkeletalMesh`, `RequestAsyncLoad called with empty or only null assets`, `Failed to load PawnClass`).
- `ServerConfig/License.cfg` ships empty. Unlike Squad, no server license is documented for
  Squad 44, and an unlicensed test server registered with Steam and answered A2S as public.
