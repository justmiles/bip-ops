# Myth of Empires

Myth of Empires dedicated server, Steam app 1794810 (anonymous SteamCMD, about 8.3 GB). The game
itself is Steam app 1371580. Unreal Engine 4.27. Checked on 2026-12-28 on build 27622012
(GameVersion `STEAM_Server_1_130_0`, the same build as the client; JUST-65).

The app lists only Windows, but its depot also ships a complete native Linux server in
`LinuxPrivateServer/` (`MOE/Binaries/Linux/MOEServer`; the shipped `MOEServer.sh` names a binary
that does not exist). This image runs that Linux build, so there is no Wine. `.bip-ops.yaml` sets
`steamplatform: windows` so SteamCMD downloads the depot that contains it. The Windows half of
the download goes unused.

Only the single standalone server is supported, not the multi-server cluster (lobby, battle and
Redis servers). Workshop mods are left out.

## Run

```sh
docker run -d --name moe \
  -e BIPOPS_GAMESERVER=mythofempires \
  -e MOE_SERVER_NAME="My Myth of Empires Server" \
  -p 11888:11888/udp -p 12888:12888/udp \
  -v moe-game:/game -v moe-backups:/backups \
  justmiles/bipops
```

The server advertises both ports in the Steam server list exactly as configured, so publish each
with the same number outside and inside. Five-digit ports work (some guides say they do not; that
was the Windows build). Two servers on one host only need different port numbers.

## Ports

| Port | Variable | Purpose |
| ---- | -------- | ------- |
| 11888/udp | `MOE_PORT` | Game port (`-Port`), advertised in the Steam list |
| 12888/udp | `MOE_QUERY_PORT` | Steam query port (`-QueryPort`, A2S) |
| 13888/tcp | `MOE_RCON_PORT` | Remote console ("shutdown service"). Bound to 127.0.0.1 with a random key per launch; never publish it |

## Settings

Checked on a running server (without a game client):

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `MOE_SERVER_NAME` | `BipOps Myth of Empires` | Server name (`-SteamServerName` and `-SessionName`, up to 63 characters; `"` and `\` are removed). The A2S reply shows it |
| `MOE_MAP` | `central` | `central` (`LargeTerrain_Central_Main`) or `eastern` (`LargeTerrain_Central2_Main`). The A2S reply shows it. Each map has its own world file, so switching maps starts (or returns to) another world |
| `MOE_SAVE_INTERVAL_MINUTES` | `5` | Autosave interval, 1-60 (`-SaveGameIntervalMinute`; the log prints `tick interval:<n>`). The first autosave comes about 3 minutes after the start |

Passed to the server but **not yet confirmed** (the effect can only be seen from a game client;
neither the log, the A2S reply nor the save shows them):

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `MOE_SERVER_PASSWORD` | (none) | Join password (`-PrivateServerPassword`, up to 32 characters). A2S still reports the server as public with it set |
| `MOE_PVP` | `false` | `true` for PvP (`-GameServerPVPType=0`), `false` for PvE (`1`) |
| `MOE_MAX_PLAYERS` | `50` | Player slots, 1-150 (`-MaxPlayers`). A2S always reports 0 slots |
| `MOE_DIFFICULTY` | `1` | Map difficulty rate, 1-10 (`-MapDifficultyRate`) |
| `MOE_ADMINS` | (none) | Admin SteamID64 values, separated by commas, semicolons or spaces (`-ServerAdminAccounts`) |
| `MOE_SERVER_ID` | `100` | Server id. The world file is `<map>_<id>.sav2`: a new id starts a new, empty world. Keep it fixed |

`start.sh` validates every value and falls back to the default with a warning. Settings live on the
command line only; the server writes no settings INI of its own.

Not used: `-UseACE` (anti-cheat) and `-NotCheckServerSteamAuth` (turns off the Steam login check;
not needed, the server logs on to Steam and lists itself without it). `-OutAddress` is not set:
the server registers with Steam under the public address on its own. The developer service
registration (`RegisterServerInfo`) never runs for a standalone server.

## Remote console

`-bStartShutDownServiceInPrivateServer=true` starts a Source-style RCON console on
`MOE_RCON_PORT`, with `-ShutDownServiceKey` as the password. `start.sh` makes a new random key at
every launch and writes it to `/home/bipops/.bipops-moe-rcon` (mode 600), where
`svc-metrics rcon <command>` reads it. The server logs the key at start (`Remote Console Server
Initianlized, Port : N, Password : <key>`) and in its command line; both are masked. Every
command is answered with `process cheat manager succeed! no response!`. `SaveWorld` saves.
Guides say `GetPlayers` crashes the server; it was not tried.

## World, saving and backups

The world is `MOE/Saved/SaveGames/World/<map>_<ServerId>.sav2` (about 22 MB for a new world) plus
`.bak2`, the previous save. Player saves go next to it. The server writes each save to a temporary
file and renames it, so a backup taken while it runs always holds a whole save. A save takes about
0.2 s. The backup directory is `MOE/Saved/SaveGames`.

**Stop:** SIGTERM tears the server down in about 13 s *without saving*. The server therefore starts
with TERM, INT and HUP blocked; on stop `start.sh` sends `SaveWorld` over the console, waits for
`OnSaveLevelData, save succeed` (up to 7 s), then ends the process. Measured: the whole stop
including the stop backup took 7.6 s, and the stop backup's `.sav2` matched the live file (md5).
A stop therefore loses nothing that the server holds; only a crash loses up to
`MOE_SAVE_INTERVAL_MINUTES`.

Restoring a snapshot (`POST /api/backups/<name>/restore`) puts its `.sav2` in place and the server
loads it at the relaunch (checked by md5 and the `LoadLevel succeed` line).

## Readiness and players

`SERVER_STATE_OPENED` is logged about 35 s after launch, but the game thread then stalls for about
33 s. The ready line is the first `LoadFuBenData, load level succeed` after that stall (about 70 s
after launch). A2S answers on the query port within a minute of that.

The player count is not reported yet (`strategy: none`): A2S says 0/0 slots with nobody on, and no
join line from a real client has been seen. Once a real join shows the count in A2S (or a log line),
switch `.bip-ops.yaml` to that.

## Resources

About 12.5-13.5 GB of memory (resident) with nobody on, and under one CPU core when idle (4 cores
for the first minute of the boot). Plan for 16 GB.
