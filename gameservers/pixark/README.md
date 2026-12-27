# PixARK

PixARK dedicated server (Steam app 824360, anonymous SteamCMD, about 2.5 GB, Windows build run
headless under distro Wine, no display). The game itself is Steam app 593600. The server is built
on ARK: Survival Evolved's engine (it reports "ARK Version: 1.253"). Checked on 2026-12-27 (JUST-114).

## Run

```sh
docker run -d --name pixark \
  -e BIPOPS_GAMESERVER=pixark \
  -e S6_KILL_GRACETIME=6000 \
  -e PIXARK_SESSION_NAME="My PixARK Server" \
  -e PIXARK_SERVER_PASSWORD=secret \
  -p 7777:7777/udp -p 7778:7778/udp -p 27015:27015/udp -p 27018:27018/tcp \
  -v pixark-game:/game -v pixark-backups:/backups \
  justmiles/bipops
```

The server advertises its ports to clients and to the Steam server list, so publish each one with
the same number outside and inside, and set the matching variable if you change one. Two servers
on one host need different numbers for every port.

## Ports

| Port      | Variable            | Purpose |
| --------- | ------------------- | ------- |
| 7777/udp  | `PIXARK_PORT`       | Game port; A2S advertises it as the join port |
| 7778/udp  | (game port + 1)     | The socket the server binds (ARK's raw UDP port) |
| 27015/udp | `PIXARK_QUERY_PORT` | Steam query (A2S, server list) |
| 27018/tcp | `PIXARK_CUBE_PORT`  | Cube port: streams the voxel terrain to clients (TCP) |
| 27020/tcp | `PIXARK_RCON_PORT`  | RCON (admin password); keep it private |

Measured on v1.253: the server binds UDP game port + 1 and the query port, and TCP on the cube and
RCON ports. Nothing binds the game port itself, but A2S and the session advertise it
(`P2PPORT`), so publish it too. The query port must not be game port + 1.

## Settings

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `PIXARK_SESSION_NAME` | `BipOps PixARK Server` | Server list name (spaces work; `?` is dropped, up to 63 characters) |
| `PIXARK_SERVER_PASSWORD` | (none) | Join password |
| `PIXARK_ADMIN_PASSWORD` | (generated) | Admin password: in game `enablecheats <password>`, and the RCON login. Generated once and kept in `/game/.pixark-admin-password.generated` when unset |
| `PIXARK_MAX_PLAYERS` | `10` | Player slots, 1-70 (on the command line: the INI value is ignored) |
| `PIXARK_MAP` | `CubeWorld_Light` | `CubeWorld_Light` (voxel world) or `SkyPiea_Light` (sky islands); each map keeps its own worlds |
| `PIXARK_WORLD_NAME` | `bipops` | World save name (letters, digits, `-`, `_`; up to 32). A new name creates a new world; the old one stays |
| `PIXARK_SEED` | (random) | Terrain seed for a **new** world (1-2147483647). An existing world keeps its seed (World.ini) |
| `PIXARK_PVE` | `true` | `true` = PvE, `false` = PvP (A2S rule `SESSIONISPVE_i` 1 or 2) |
| `PIXARK_AUTOSAVE_MINUTES` | `15` | Autosave interval in minutes (1-120) |

Settings go into `ShooterGame/Saved/Config/WindowsServer/GameUserSettings.ini` (`[ServerSettings]`,
`[SessionSettings]`), merged in place at every start: the server rewrites the file and drops keys
that hold the default (for example `ServerPVE=True`). Passwords are only in that file, never on the
command line, which the server logs. It also logs the RCON password at start
(`RCONServer Initianlized, Password : ...`); `start.sh` masks both passwords in its output.

Each setting above was checked on a running server: name, slots, password flag, map and PvE in the
A2S reply and rules; seed in `World.ini` (`ServerSeed`) and the log (`used CubeworldGlobalSeed`);
autosave by the "Started saving world" interval; the admin password by an RCON login. XP, taming,
harvest, difficulty and day-length multipliers are not offered: none of them can be read back from a
server without a player.

## Startup

A new world generates its terrain at the first start: about 1.5 minutes until `Full Startup`,
then about 2 more minutes (`generate all terrain data`) before `server is ready` and the Steam
registration. The ready signal is the Steam registration line
(`FOnlineAsyncTaskSteamCreateServer bWasSuccessful: 1`); A2S answers from then on. An existing
world loads its terrain from `terrain.db` and is ready after about the same time.

Wine's GStreamer backend is disabled (`WINEDLLOVERRIDES=winegstreamer=d`): with it, a plugin crash
(`bit out of range 0 - FD_SETSIZE`) made the server exit silently while loading the map.

## Saving and stopping

- Autosave every `PIXARK_AUTOSAVE_MINUTES` (the world `.ark` file); the voxel terrain is an SQLite
  database (`terrain.db`) the server writes continuously.
- Stop: `start.sh` sends RCON `saveworld`, then a console Ctrl+C (SIGINT to the game under Wine),
  which saves again and exits within a second (`Log file closed`). The game starts with TERM blocked
  and the wineserver ignores TERM (noterm shim), so the container's TERM does not kill it first.
  The game process exits about 1 s after the Ctrl+C; `start.sh` then SIGKILLs what is left of Wine
  (`wineserver -k` waits ~15 s for Wine's helper services such as `services.exe`, which made
  stops run into the kill). Use `S6_KILL_GRACETIME=10000`. A stop takes: the platform's stop backup
  (rsnapshot `latest`, run before the game gets TERM; it copies all of `terrain.db`, ~9.5 s at
  0.76 GB), then the grace as a fixed wait (s6 sleeps all of it even after every process exits).
  The stop hook is bounded to 9 s (RCON 3 s + exit wait 5 s + 1 s; measured ~1 s). So the backup
  has ~18 s of Nomad's 30 s; a world past ~1.5 GB at this disk speed would run into the kill.
- Saves: `ShooterGame/Saved/CubeServers/<map>/<world>/` (`Map/<map>.ark`, `terrain.db`,
  `World.ini`, player and tribe files). The whole `ShooterGame/Saved` folder is the backup dir
  (without `Logs/`).

## Players

`listplayers` over RCON replies `No Players Connected` and A2S shows `Players: 0/N` on an empty
server; neither has been seen with a player yet, so `.bip-ops.yaml` uses `strategy: none` (ready
signal only, no player count, idle shutoff off). Switch to `strategy: a2s` after a real join shows
in A2S.

## Logs

The log is very noisy (a `CheckSaveLayer` line per frame during saves, hundreds of
`not find type` lines per world load); `start.sh` drops those lines from its output. The full log
stays in `ShooterGame/Saved/Logs/` (the last three runs).
