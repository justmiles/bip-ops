# EXFIL

EXFIL Dedicated Server (Steam app 3093190, anonymous SteamCMD, native Linux Unreal Engine 5
server, no Wine, no display). The game itself is Steam app 860020 (Tiny Leviathan). Checked on
2026-12-29 (JUST-84):

- The anonymous download is the full server: about 2.2 GB on disk (Linux depot 3093191, 2.2 GB;
  the "4.3 GB" in community notes adds the Windows depot), with
  `Exfil/Binaries/Linux/ExfilServer-Linux-Shipping` (329 MB) and the LinuxServer paks.
- Version `0446-CL3559` (log: `Exfil version 0446-CL3559`, A2S rule `Build_s`), Steam build
  27521114 of 2026-12-19, the "Build 0446-CL3559" update. The client was patched on 2026-12-24 to
  hotfix `0446-CL3653`, a client-side fix for solo missions; there is no newer server build.
  Whether a CL3653 client joins a CL3559 server needs a real client to confirm.
- The binary is 64-bit and needs no i386 multiarch; `ldd` finds every library. The "32-bit" note
  only applies to SteamCMD itself.
- No Steam account, login token (GSLT) or key is needed: the server registers in Steam's server
  list (`ISteamApps/GetServersAtAddress` shows it with `appid 860020`, `gamedir exfil`).

## Run

```sh
docker run -d --name exfil \
  -e BIPOPS_GAMESERVER=exfil \
  -e EXFIL_SERVER_NAME="My EXFIL Server" \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v exfil-game:/game -v exfil-backups:/backups \
  justmiles/bipops
```

## Ports

| Port      | Variable           | Purpose |
| --------- | ------------------ | ------- |
| 27015/udp | `EXFIL_QUERY_PORT` | Steam query (A2S) and server list (`-QueryPort`) |
| 7777/udp  | `EXFIL_PORT`       | Game port (`-Port`), advertised to Steam only |

The server uses `SteamSocketsNetDriver`: the A2S rules say `CONMETHOD=P2P`,
`P2PADDR=<server steam id>`, `P2PPORT=<-Port>`, and clients connect over Steam networking
(Steam Datagram Relay; Steam's list shows an `sdr_loc` for the server). Nothing binds the game
port: `/proc/net/udp` shows only the query port and one random high port that Steam networking
opens outbound. Steam's server list shows the server at `<ip>:<query port>` with
`gameport` = `-Port`, so keep both numbers the same inside and outside (the platform mirrors
them). Each server on a host needs its own pair; two containers never share a port inside, since
each has its own network namespace.

The status API (`-apiport`) stays on `127.0.0.1:3000` inside the container and is not published.
RCON is off (it needs `Rcon*` keys in `DedicatedSettings.JSON`, see the server's own `README.md`).

## Settings

The server keeps its settings in JSON files under `Exfil/Saved/`. It writes the defaults on the
first start (`Created default file ...`) and rewrites some itself (it adds `"Version": 1`, and
bans go into `AdminSettings.JSON`):

| File | Holds |
| ---- | ----- |
| `ServerSettings/DedicatedSettings.JSON` | `ServerName`, `ServerPassword`, `MaxPlayerCount` (and RCON keys, if added) |
| `ServerSettings/AdminSettings.JSON` | `AdminList` (`steamId`, `name`, `adminLevel` = `Admin` or `Moderator`), `BanList` (`steamId`, `name`, `banEnd`), `VIP` |
| `ServerSettings/ServerSettings.JSON` | Lobby and vote rules: `AutoStartTimer`, `MinAutoStartPlayers`, `AFKKickTimer`, vote-kick, reinforcements, night vision, spectating |
| `ServerSettings/Community.JSON` | The community page text shown to players |
| `MatchSettings/Missions/*.JSON` | One file per mission: `GameMode`, `NextMap`, `TimeOfDay`, `Weather`, `Timer`, `TeamA`/`TeamB`, `AIEnabled`, `AIDifficulty`, `AIAmount`, ... |
| `MatchSettings/Rotations/Mission Rotation.JSON` | `Missions`: the mission files the server plays in turn |
| `MatchSettings/LoadoutSettings/LoadoutSettings.JSON` | Loadout limits |

`start.sh` sets only these, at every start:

| Variable | Default | Sets | Description |
| -------- | ------- | ---- | ----------- |
| `EXFIL_SERVER_NAME` | `BipOps EXFIL Server` | `ServerName` | Server list name |
| `EXFIL_SERVER_PASSWORD` | empty | `ServerPassword` | Join password (empty = none) |
| `EXFIL_MAX_PLAYERS` | `32` | `MaxPlayerCount` | Player slots (1-32; four teams of eight) |
| `EXFIL_GAME_MODE` | `file` | `Mission Rotation.JSON` | `standard`, `combatops`, `seekanddestroy` or `vip` makes the rotation that one mission; `file` (or empty) leaves the rotation file as it is |

**Which file wins:** the panel wins for the name, the join password and the player limit (those
three keys are set at every start; every other key in `DedicatedSettings.JSON` is kept). With a
game mode chosen, the panel also wins for the rotation file. Everything else is the file's: admins,
bans and VIPs, lobby rules, the community page, every mission file and the loadout limits are never
touched, so whatever the server or an admin saved there survives a restart and is in the backup.
Pick game mode `file` to run a hand-made rotation. A file that is not valid JSON is moved to
`<name>.broken` so the server can start.

How each was checked, on a running server (JUST-84):

- Name and slots: the A2S reply (`Name: "Fresh 2"`, `Players: 0/16`) and `/status`.
- Join password: the A2S rule `Password_s` is `AA==` with no password and a 16-byte encrypted
  value with one (it changes with the password), and the log reads it back as
  `Misultin.Host.ServerPassword = "..."` (masked by `start.sh`). Whether a client is asked for it
  needs a real client.
- Game mode: the A2S rule `ModeName_s` follows the rotation's first mission (`StandardExfil`,
  `CombatOps`, `DestroyAA` for Seek and Destroy, `VIP`).
- Kept files: a ban, `AFKKickTimer: 300` and a two-mission rotation written before a start had the
  same md5 after it, with game mode `file`.

Not offered, because nothing short of a game client shows an effect: admins (`AdminList`; the
server keeps the list but logs nothing about it), and the per-mission settings (map, time of day,
weather, round timer, teams, AI). An empty server stays in the `Lobby` map; a match only starts
with players (`MinAutoStartPlayers`, default 2; with 0 no match started either). They can still be
edited in the files. There is no auto-restart or scheduled restart setting (none in the files or
the binary's strings), and the rotation is the only map rotation.

## Data and backups

The backupdir is `/game/Exfil/Saved`, without `Logs/`, `Crashes/` and
`Config/CrashReportClient/`. There is no world: what has to survive a restart is the
`ServerSettings/` and `MatchSettings/` files above (plus `lastrun.json`, the last version run). No
player statistics are written on the server (nothing else appears under `Saved/` on an empty
server; a match with players may add files, which the backup then covers too).

## Stop

SIGTERM ends the server cleanly in about 1 s (`LogExit: Game engine shut down`, `Exiting.`, exit
143); it has nothing to save. A measured stop with the stop backup took 1.5 s
(`[stop] ... game exited after 1260 ms`, `done after 1476 ms`).

## Readiness and players

Ready is `[EX_BP_GI_C_...] Dedicated Server Created`, logged once the Steam session is registered,
5-10 s after launch on a warm disk. By then the lobby map is loaded and the P2P listen socket is up
(`SteamSocketsNetDriver ... started listening on 7777`), A2S answers and the server is in Steam's
list. A first start from an empty volume (download included) was ready after 226-261 s at the test
disk cap.

A2S answers on the query port (`Players: 0/<MaxPlayerCount>`, folder `exfil`, GameID 860020), and
`/status` on 127.0.0.1:3000 reports `players`. No join has been seen yet, so `metrics.strategy` is
`none` (ready-only: no player count, no `server_ready`, idle shutoff stays off). Once a real join
shows in A2S, switch to `strategy: a2s` (the block is already filled in).

## Measured (JUST-84)

- Three first starts from empty volumes, each ready (download included) after 226, 247 and
  261 s at the test disk cap. A second start on the same volume came back with the same name,
  password (`Password_s` unchanged), slots and mode.
- An empty server ran 31 minutes (sampled every minute) without exiting or restarting: 170-190 MB
  of memory, about 0.1 vCPU. A match needs players to start, so match load is unmeasured; a
  community guide gives 2 vCPU and 4 GB as the minimum.
- Backup and restore: a ban and a two-mission rotation overwritten after a backup came back with
  the API restore (`/api/backups/latest.0/restore`, same md5), and the restarted server advertised
  the restored mode.
- Stops with the stop backup: 1.4-1.6 s, also after 31 minutes up.
- `EXFIL_PORT=7778 EXFIL_QUERY_PORT=27016`: A2S answered on 27016, `P2PPORT=7778`, and Steam's
  list showed `<ip>:27016` with `gameport` 7778.
- `verify-gameserver.sh exfil --port 27015` passed on `justmiles/bipops:sha-2a88eb9`.

## Gotchas

- stdout is block-buffered on a pipe: it stopped mid-boot. `start.sh` sends stdout to `/dev/null`
  and follows `Saved/Logs/Exfil.log`.
- The server logs the join password in clear (`Misultin.Host.ServerPassword = "..."`).
  `start.sh` masks it by value (`mask-secrets`) and by pattern (for passwords under 3 characters).
  The log file on the volume still holds it; it is not in the backups.
- The server reports to the developer's master list (`exfil.onrender.com`, `remoteConfig.json`)
  and to Sentry on a crash; both are outbound only.
- Harmless at boot: `[S_API FAIL] Tried to access Steam interface ... before SteamAPI_Init
  succeeded`, `STEAM: Server setting ... overflows Steam SetGameTags call`,
  `Failed to load file: ../../../Exfil/Saved/remoteConfig.json` (fetched right after).
