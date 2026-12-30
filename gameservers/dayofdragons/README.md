# Day of Dragons

Day of Dragons Dedicated Server (Steam app 1088320, anonymous SteamCMD, about 2.8 GB, native Linux
Unreal Engine 5.2 server, no Wine, no display). The game itself is Steam app 1088090. Checked on
2026-12-28 (JUST-78): the install is the full server (`DragonsServer-Linux-Shipping`, 170 MB, plus a
2 GB IoStore pak), server version 1.2.34.1 (`Server Build Version: 1.2.34.1.S360`), Steam build
27526190, updated the same day as the client (build 27524860), so it is current. The binary is
64-bit (ELF class 2); the "32-bit" label in older notes is wrong for this build.

## Run

```sh
docker run -d --name dayofdragons \
  -e BIPOPS_GAMESERVER=dayofdragons \
  -e DAYOFDRAGONS_SERVER_NAME="My Dragon Server" \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v dayofdragons-game:/game -v dayofdragons-backups:/backups \
  justmiles/bipops
```

## Ports

| Port      | Variable                  | Purpose |
| --------- | ------------------------- | ------- |
| 27015/udp | `DAYOFDRAGONS_QUERY_PORT` | Steam query (A2S) and the game traffic itself (`-QueryPort`) |
| 7777/udp  | `DAYOFDRAGONS_PORT`       | Game port (`-Port`), advertised to Steam only |

The server uses Unreal's `SteamNetDriver`: the A2S rules say `CONMETHOD=P2P`, `P2PADDR=<server
steam id>`, `P2PPORT=<-Port>`, and clients connect over Steam networking through the query port's
socket. Nothing binds the game port (checked in `/proc/net/udp`: only the query port and two
loopback Steam sockets). Steam's server list (`ISteamApps/GetServersAtAddress`) shows the
server at `<ip>:<query port>` with `gameport` = `-Port`, so keep both numbers the same inside
and outside (the platform mirrors them). Each server on a host needs its own pair.

## Settings

`start.sh` writes `Dragons/Saved/Config/LinuxServer/Game.ini` at every start from these
variables, under `[/Game/_Dev/Runtime/Classes/DragonsGI.DragonsGI_C]` (the section this build
reads: an older guide's `DragonsGameInstance` section is not used). The server does not rewrite
the file.

| Variable | Default | Game.ini key | Description |
| -------- | ------- | ------------ | ----------- |
| `DAYOFDRAGONS_SERVER_NAME` | `BipOps Day of Dragons Server` | `-SteamServerName` | Server list name |
| `DAYOFDRAGONS_MAX_PLAYERS` | `50` | `iMaxPlayers` | Player slots (1-200) |
| `DAYOFDRAGONS_AUTOSAVE_SECONDS` | `60` | `iAutoSaveSeconds` | Autosave interval in seconds (60-3600; the game's default is 300) |
| `DAYOFDRAGONS_GROWTH_MULTIPLIER` | `1` | `iGrowthRateMultiplier` | How fast dragons grow (1-10) |
| `DAYOFDRAGONS_MAX_CLANS` | `255` | `iMaxClans` | Clans allowed on the server (1-255) |
| `DAYOFDRAGONS_MAX_CLAN_MEMBERS` | `1000` | `iMaxClanMembers` | Members per clan (10-1000) |
| `DAYOFDRAGONS_ROLEPLAY` | `false` | `bRoleplay` | Mark the server as roleplay |
| `DAYOFDRAGONS_GROUP_DAMAGE` | `false` | `bEnableGroupDamage` | Players in the same group can hurt each other |
| `DAYOFDRAGONS_DISABLE_GROWTH` | `false` | `bDisableGrowth` | Dragons do not grow |
| `DAYOFDRAGONS_DISABLE_GLOBAL_CHAT` | `false` | `bDisableGlobalChat` | Turn off global chat |

How each was checked, on a running server: the name and slots show in the A2S reply
(`Players: 0/24`); the autosave interval in the log (`[EventServerAutoSave] AutoSave timer
started. Saving every 90.0 seconds!`) and in the save file's mtime; the rest in the A2S rule
`SSI_s`, which the server builds from its settings. Decoded one key at a time (JUST-78):

```
SSI_s = 0 R 0 G 0 0 0 0 0 N 0 0 5 C . <maxclans> - <maxclanmembers> _ <maxlatencyms> | <growth, 2 digits> : 10000
          R = bRoleplay, G = bEnableGroupDamage, N = bDisableGrowth, C = bDisableGlobalChat
```

Defaults give `00000000000050.255-1000_0|01:10000`. All ten settings at once gave
`01010000010051.9-15_0|04:10000`. `iMaxClanMembers` below 10 reads back as 10.

Not offered, because nothing short of a game client shows an effect:

- `sServerPassword`: A2S, the Steam server list (`password: 0`) and `SSI_s` all stay
  unchanged with a password set. The value never shows in the log. A guide says admins then
  type `/admin <join password>` in chat, which would give admin to everyone on the admin list
  who knows the join password. Untested.
- `sServerAdmins`, `sServerMOTD`, `bDisablePVP` and `iCorpseDespawnTime` change nothing in
  A2S, `SSI_s` or the log.
- `iMaxLatencyMS` shows in `SSI_s`, but kicking laggy players needs a client to check.
- `bDisableDD` stays off because it turns off the game's cheat checks.
- `sMap`: the pak holds one playable map (`Map_SV_Forest_Persist`, Forgotten Forest, the default)
  and a test map, so there is nothing to choose.
- `iDailyRestartHour`: with `iDailyRestartHour=0`, a server running across 00:00 UTC did not
  exit, log anything or restart (checked to 00:05). `start.sh` leaves it out. If the server ever
  exits by itself with status 0, `start.sh` starts it again on the same world.

## Data and backups

The backupdir is `/game/Dragons/Saved/SaveGames`. An empty server writes
`Clans/ClanData.sav` (GVAS, `Save_ClanRegister_C`) on every autosave tick, starting one
interval after `AutoSave timer started`. The autosave writes no log line, but the file's mtime
shows the interval. Player characters save next to it once players exist; that needs a client to
see. Config (`Saved/Config`) is rewritten at every start, and logs (`Saved/Logs`) stay out of
the snapshots.

## Stop and save

The world saves only on the autosave timer. There is no console, no RCON (none in the binary
or the paks) and no command port. SIGTERM ends the game without a save: `Engine exit
requested`, `Game engine shut down` about 2 s later, and no file in `SaveGames/` changes (checked
by mtime). After that the process hangs for about 80 s in engine teardown (EOS WebRTC threads
`still alive`) before it exits with 143, which is far over the platform's 30 s.
`start.sh` traps the stop, waits for `LogExit: Game engine shut down` (at most 10 s) and then
KILLs the process. Nothing is written in that window.

So a stop, like a crash, loses at most one autosave interval: 60 s by default. A measured stop with
the stop backup took 3.7-5.3 s (`[stop] ... done after 3732 ms`; 5.3 s after 33 minutes up). The stop backup's
`ClanData.sav` matched the live file (md5).

## Readiness and players

Ready is `[EventServerAutoSave] AutoSave timer started`, logged right after `All sub levels
loaded!`. On a warm disk that comes about 90 s after launch, and the map load takes 80 s of it.
The Steam session is registered a few seconds after launch, before the map is playable, so A2S
answering is not the ready signal.

A2S answers on the query port (`Players: 0/<iMaxPlayers>`, folder `dayofdragons`, GameID
1088090), and the server shows in Steam's list with no account or token. No join has been seen
yet, so `metrics.strategy` is `none` (ready-only: no player count, no `server_ready`, idle
shutoff stays off). Once a real join shows in A2S, switch to `strategy: a2s` (the block is
already filled in).

## Gotchas

- stdout is block-buffered on a pipe: it stopped mid-boot for minutes. `start.sh` sends stdout to
  `/dev/null` and follows `Saved/Logs/Dragons.log`.
- Running from `/game` itself is fine (unlike The Front): every boot loaded the map.
- Harmless at boot: `LogStreaming: Error: CreateExport ... Could not find class object for
  GFurBody` (the fur plugin has no server module), `LogFMOD: Error: ... Debug_Initialize`, and
  `[S_API FAIL] Tried to access Steam interface ... before SteamAPI_Init succeeded`.
- Memory: an empty server used 5.3 GB after boot, rising to 5.8 GB, where it stayed (33 minutes, sampled every
  2 minutes), at about 0.23 vCPU. It did not exit by itself, and its autosave kept running.
