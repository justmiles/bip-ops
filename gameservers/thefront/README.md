# The Front

The Front Linux Dedicated Server (Steam app 2334200, anonymous SteamCMD, about 3.2 GB, native
Linux UE4 server, no Wine, no display). The game itself is Steam app 2285150. Checked on
2026-12-28 (JUST-105): the install is the full server, version 1.5.10 (`version1.5.10.txt`,
log `SymbolMatchString=Steam_Server_1510`). The Windows server (app 2612550) ships the same
build on the same day, so the Linux build is not behind it.

## Run

```sh
docker run -d --name thefront \
  -e BIPOPS_GAMESERVER=thefront \
  -e THEFRONT_SERVER_NAME="My The Front Server" \
  -e THEFRONT_SERVER_PASSWORD=secret \
  -p 5001:5001/udp -p 5002:5002/udp -p 27015:27015/udp \
  -v thefront-game:/game -v thefront-backups:/backups \
  justmiles/bipops
```

The server advertises its game port and beacon port in its Steam session (A2S `P2PPORT` and the
`BeaconPort_i` rule), so publish each port with the same number outside and inside, and set the
matching variable if you change one.

## Ports

| Port      | Variable                 | Purpose |
| --------- | ------------------------ | ------- |
| 5001/udp  | `THEFRONT_PORT`          | Game port (the join port A2S advertises) |
| 5002/udp  | `THEFRONT_BEACON_PORT`   | Beacon port (advertised in the session rules) |
| 27015/udp | `THEFRONT_QUERY_PORT`    | Steam query (A2S, server list) |
| 5003/tcp  | `THEFRONT_SHUTDOWN_PORT` | Shutdown service; the server binds it on 127.0.0.1 only. Do not publish. |

## Settings

All settings are command-line flags: the Linux server does not read a `ServerConfig.ini` (a test
with only an ini file applied none of its values).

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `THEFRONT_SERVER_NAME` | `BipOps The Front Server` | Name in the server list (A2S rule `ServerName_s`) |
| `THEFRONT_SERVER_PASSWORD` | _(empty)_ | Join password (blank = none; A2S rule `FServerInfoData_HasPWD_b`). Masked in the log. |
| `THEFRONT_MAX_PLAYERS` | `10` | Passed as `MaxPlayers` in the map URL and as `-QueueThreshold` |
| `THEFRONT_SAVE_MINUTES` | `5` | Autosave interval in minutes (1-120), `-SaveWorldInterval` in seconds |

Each value above was read back from the running server: name and password from A2S_RULES on the
query port, the autosave interval from the `LogSave: start saving game` lines (120 s apart with
2 minutes, 300 s by default).

Not offered, because nothing on an empty server shows whether they work:

- `MaxPlayers` / `-QueueThreshold`: A2S always reports 200 slots whatever the value. The cap is
  passed anyway; a real join test has to show what limits players.
- PvP/PvE (`-ServerFightModeType`): the session rule `GameMode_s` stays `PVP` with 0 and with 1,
  and the log does not differ.
- Self and friendly damage, anti-cheat, experience and gathering rates (`-IsCanSelfDamage`,
  `-PlayerAddExpRate`, ...): accepted on the command line, no visible effect without a client.
- Admins (`-ServerAdminAccounts=<steamid>`): `Saved/GameStates/Accounts/GM.csv` (account, GM
  level, can login, can chat) did not list the passed Steam ID. Needs a client to test.
- `-OutIPAddress`: A2S shows `P2PADDR=0.0.0.0`; whether a join needs the public address is open
  until a real client joins.

## Data and backups

`start.sh` passes `-UserDir=/game/thefront`; the backupdir is `/game/thefront`:

- `Saved/GameStates/Worlds/ProjectWar_Start.{basic,construct,foliage}.sav`: the world (~20 MB new)
- `Saved/GameStates/{ConstructData,GuildData}.sav`, `Players/`, `Accounts/*.csv`
- `Saved/GameStates_<date>_<hour>/`: the server's own world copies (kept out of the snapshots)
- `Saved/Logs/`: logs (kept out of the snapshots)

## Stop and save

SIGTERM saves: the server logs `receive signal, signal=15`, `server going to saving and
shutdown`, writes every save file (`LogSave: save game completed`), updates its own world copy
and exits 0, about 2.5 s on a new world. No stop hook is needed. Autosave runs every
`THEFRONT_SAVE_MINUTES`, so a crash loses at most that much.

## Gotchas

- **Not from `/game`.** With `/game` as its root folder (the folder holding `ProjectWar/` and
  `Engine/`) the server crashes on every boot while loading the map: `Could not find SuperStruct
  BP_GameMode_Game_C to create BP_Test_GameMode_Game_C`, after several `Couldn't find file for
  package` errors. The same files in a subfolder boot every time. `start.sh` therefore hardlinks
  `ProjectWar/` and `Engine/` into `/game/.server-root` at each start and runs from there. This
  may be the "Linux build only works after a clean reinstall" note in community guides.
- The stock `ProjectWarServer.sh` calls `ProjectWarServer-Linux-Shipping`, which does not exist;
  the binary is `ProjectWar/Binaries/Linux/TheFrontServer`.
- The server logs its full command line (`LogInit: Command Line:`), password included:
  `start.sh` launches through `run-masked.sh`.
- A2S `Name` is the Steam server id, not the server name; the in-game list shows `ServerName_s`.

## Metrics

`strategy: none` with a ready pattern (svc-metrics ready-only mode) until a real client has
joined: A2S answers on the query port (`Players: 0/200`), but no join has been seen yet, so the
player count is not reported and idle shutoff stays off. Ready is the Steam session line
(`LogOnlineSession: ... STEAM: ...`), the last boot step, about 60 s after launch.

## Resources

Measured on 1.5.10 with an empty server: about 6.8 GB of memory (7.1 GB peak during boot), about
0.5 vCPU at `-Game.MaxFrameRate=35`. Install 3.2 GB plus about 50 MB of saves on a new world.
