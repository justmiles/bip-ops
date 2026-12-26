# Squad Server

Native 64-bit Linux dedicated server for Squad, Unreal Engine 5. Installed with anonymous
SteamCMD (app `403240`, about 14 GB; tested on v10.7.1). Clients use app `393380`.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=squad \
  -e SQUAD_SERVER_NAME="BipOps Squad Server" \
  -e SQUAD_MAX_PLAYERS=100 \
  -e SQUAD_ADMINS=76561198000000000 \
  -p 7787:7787/udp \
  -p 27165:27165/udp \
  -p 15000:15000/udp \
  -v /path/to/squad/game:/game \
  -v /path/to/squad/backups:/backups \
  justmiles/bipops
```

## Ports

| Port  | Protocol | Variable            | Description                                                         |
| ----- | -------- | ------------------- | ------------------------------------------------------------------- |
| 7787  | UDP      | `SQUAD_PORT`        | Game port (`Port=`)                                                 |
| 27165 | UDP      | `SQUAD_QUERY_PORT`  | Steam query port (`QueryPort=`)                                     |
| 15000 | UDP      | `SQUAD_BEACON_PORT` | Beacon port (`BeaconPort=`), advertised in the server's session     |
| 21114 | TCP      | `SQUAD_RCON_PORT`   | Remote console. 127.0.0.1 only unless `SQUAD_RCON_PASSWORD` is set  |

All three UDP ports are real kernel sockets (tested 2026-12-26: the log shows `IpNetDriver
listening on port 7787` and `... 15000`, and `/proc/net/udp` lists 7787, 15000 and 27165).
The server advertises its ports through its online session (`BeaconPort_I` in
`ShowServerInfo`), so publish each one on the same number outside and inside. Give every server
on a host its own beacon port. Nothing binds the "+1" ports (7788, 27166) some guides open.

## Environment Variables

### Launch

| Variable                | Default   | Description                                                                 |
| ----------------------- | --------- | --------------------------------------------------------------------------- |
| `SQUAD_PORT`            | `7787`    | Game port                                                                   |
| `SQUAD_QUERY_PORT`      | `27165`   | Steam query port                                                            |
| `SQUAD_BEACON_PORT`     | `15000`   | Beacon port                                                                 |
| `SQUAD_MAX_PLAYERS`     | `100`     | Player cap. Written to `Server.cfg` and passed as `FIXEDMAXPLAYERS`         |
| `SQUAD_PASSWORD`        | _(empty)_ | Join password. Masked in the log. See "Join password" below                 |
| `SQUAD_RCON_PASSWORD`   | _(empty)_ | Opens the remote console on all interfaces with this password. Masked       |
| `SQUAD_RCON_PORT`       | `21114`   | Remote console port (TCP)                                                   |
| `SQUAD_MAP_ROTATION`    | _(empty)_ | Comma-separated layer ids (e.g. `Narva_AAS_v1, Anvil_RAAS_v1`). Replaces `LayerRotation.cfg` and switches to the layer list. Empty keeps the stock map list (`LevelRotation.cfg`) |
| `SQUAD_RANDOM_ROTATION` | `ALWAYS`  | `ALWAYS` (random every match), `FIRST` (shuffle once at start, then in order) or `NONE` (in order) |
| `SQUAD_EXTRA_ARGS`      | _(empty)_ | Extra launch arguments                                                      |

Layer ids are not display names: `Narva_AAS_v1`, not `Narva AAS v1`.

### Server.cfg

| Variable                                  | Default               | Setting                            |
| ----------------------------------------- | --------------------- | ---------------------------------- |
| `SQUAD_SERVER_NAME`                       | `BipOps Squad Server` | `ServerName`                       |
| `SQUAD_RESERVED_SLOTS`                    | `0`                   | `NumReservedSlots`                 |
| `SQUAD_ADVERTISE`                         | `true`                | `ShouldAdvertise` (server browser) |
| `SQUAD_ALLOW_TEAM_CHANGES`                | `true`                | `AllowTeamChanges`                 |
| `SQUAD_PREVENT_TEAM_CHANGE_IF_UNBALANCED` | `true`                | `PreventTeamChangeIfUnbalanced`    |
| `SQUAD_TEAM_DIFF`                         | `3`                   | `NumPlayersDiffForTeamChanges`     |
| `SQUAD_REJOIN_SQUAD_DELAY`                | `180`                 | `RejoinSquadDelayAfterKick` (s)    |
| `SQUAD_SERVER_MESSAGE_INTERVAL`           | `300`                 | `ServerMessageInterval` (s)        |
| `SQUAD_TK_AUTO_KICK`                      | `true`                | `TKAutoKickEnabled`                |
| `SQUAD_TK_BAN_TIME`                       | `300`                 | `AutoTKBanTime` (s)                |

`MapRotationMode` and `RandomizeAtStart` come from the two rotation variables. Map, layer and
faction voting, demo recording and `AllowDevProfiling` are off. The other keys keep the stock
values of the shipped `Server.cfg`.

### Admins and MOTD

| Variable                  | Default                             | Description |
| ------------------------- | ----------------------------------- | ----------- |
| `SQUAD_ADMINS`            | _(empty)_                           | Comma-separated SteamID64 values, each optionally `<id>:<Group>` (`Admin`, `Moderator`, `Whitelist`). Default group `Admin` |
| `SQUAD_ADMIN_PERMISSIONS` | all but `cheat`, `debug`, `featuretest`, `demos`, `clientdemos`, `startvote` | Permission list of the `Admin` group |
| `SQUAD_MOTD`              | `Welcome to a BipOps Squad server!` | Message of the day (`MOTD.cfg`) |

`Server.cfg`, `MOTD.cfg`, `Admins.cfg`, `Rcon.cfg` and `License.cfg` are rendered on every start,
so edit them through the variables above. Hand edits to those files are overwritten.

## Licensing

Offworld licenses servers only on approved hardware and not on virtual machines, so a BipOps
server is always unlicensed: `License.cfg` is rendered empty. An unlicensed server runs normally
and is listed in the in-game browser under **Custom Servers** (filter), not with the licensed
servers. `ShowServerInfo` reports `"LICENSEDSERVER_b":false`.

## Join password and remote console

- Squad has no join password key in its config files. The password is set at runtime with the
  `AdminSetServerPassword` console command, it is taken only once the server's online session
  exists, and the server clears it on every layer change (tested 2026-12-26). `start.sh` checks
  `ShowServerInfo` every 10 seconds and sets it again whenever `"Password_b"` is `false`, so for
  up to about 15 seconds after each map change the server has no password.
- The remote console is always started, because the player count and the password both go
  through it. Without `SQUAD_RCON_PASSWORD` it listens on 127.0.0.1 only, with a random password
  made at each launch: nothing outside the container can reach it. With `SQUAD_RCON_PASSWORD` it
  listens on all interfaces with that password. `Rcon.cfg` is rendered with an empty `Password`,
  so the stock file's settings never leave a default password in place.
- The launch line, the server's own `Command Line:` echo and its `Set server password to ...`
  admin log line are masked (`run-masked.sh`).

## Updates, stop and backups

- SteamCMD updates the server on every start. The game client and server must be on the same
  version (Easy Anti-Cheat enforces it), so restart the server after a Squad patch. A client on
  another version sees the server greyed out or gets a version mismatch error when joining.
- `start.sh` refuses to launch a half-installed server (app manifest not fully installed, or a
  missing or truncated binary) and exits with an error; a restart retries the download.
- Matches are not persistent; there is no world to save, and a restart ends the current match.
  What survives is `/game/SquadGame/ServerConfig`, the backup directory: `Bans.cfg` (written by
  the game), `Admins.cfg`, the rotation files, `MOTD.cfg`, `ServerMessages.cfg` and the rest.
- The server handles SIGTERM with a normal UE shutdown; a container stop took 8 seconds.

## Metrics

Squad does not answer Steam A2S on any of its ports (it lists through Epic Online Services), so
`strategy: rcon` polls `ShowServerInfo` and reads `"PlayerCount_I":"N"`. The console password is
read from `/home/bipops/.bipops-rcon-secret` (`password_file`), which `start.sh` writes at each
launch. The server is reported ready when the console first answers, a few seconds before the
first layer finishes loading (`LogLoad: (Engine Initialization) Total time: ...`).

## Notes

- Measured idle (one layer loaded, no players): about 1.4 GiB and 0.35 vCPU. Offworld and hosting
  guides suggest much more for full servers (16 GB for 50 players, 32 GB for 80, a fast core).
- Workshop mods are not supported by this definition yet.
- The server logs harmless errors on a headless host (`LogBazaarSubsystem ... PlayerTitleIdEmpty`,
  `Nakama ... permission denied`, `AchievementsInterface was invalid`).
