# Longvinter

Longvinter Dedicated Server (Steam app 1639880, anonymous SteamCMD, about 1.8 GB, native Linux
UE5 server, no Wine, no display). The game itself is Steam app 1635450. Checked on 2026-12-28
(JUST-79): the install is the full server (build 27736251, EOS `ProductVersion=1.0.4`), and Steam
updated it the same day as the client (build 27736278), so it is current. The developer's old
GitHub download (`Uuvana-Studios/longvinter-linux-server`) says it is no longer maintained and
points to this Steam app.

## Run

```sh
docker run -d --name longvinter \
  -e BIPOPS_GAMESERVER=longvinter \
  -e LONGVINTER_SERVER_NAME="My Longvinter Island" \
  -e LONGVINTER_PASSWORD=secret123 \
  -p 7777:7777/udp \
  -v longvinter-game:/game -v longvinter-backups:/backups \
  justmiles/bipops
```

## Ports

| Port     | Variable          | Purpose |
| -------- | ----------------- | ------- |
| 7777/udp | `LONGVINTER_PORT` | Game port (`-Port`); the only socket the server opens |

Measured on build 27736251: the server binds UDP 7777 (or `-Port`) and nothing else. The query
ports from older guides (27015, 27016) are not bound, with or without `-QueryPort`, and the server
answers no Steam query: it lists itself through Epic Online Services (Redpoint EOS). The EOS
session is built from the listening address, so keep the same number outside and inside (the
platform mirrors it).

## Settings

`start.sh` writes `Saved/Config/LinuxServer/Game.ini` (under `-UserDir=/game/longvinter`) at
every start from these variables:

| Variable | Default | Game.ini key | Description |
| -------- | ------- | ------------ | ----------- |
| `LONGVINTER_SERVER_NAME` | `BipOps Longvinter Server` | `ServerName` | Server list name (also the EOS session name) |
| `LONGVINTER_PASSWORD` | _(none)_ | `Password` | Join password, letters and digits only. Any other character makes `start.sh` exit with an error (the game accepts only A-Z, a-z, 0-9). |
| `LONGVINTER_MAX_PLAYERS` | `32` | `MaxPlayers` | Player slots (1-100) |
| `LONGVINTER_MOTD` | `Welcome to Longvinter Island!` | `ServerMOTD` | Message of the day (shown on the island's signs) |
| `LONGVINTER_WEBSITE` | _(none)_ | `CommunityWebsite` | Link players can open in game |
| `LONGVINTER_TAG` | `none` | `ServerTag` | One search tag for the server list |
| `LONGVINTER_ADMIN_IDS` | _(none)_ | `AdminSteamID` | Admin EOS ids (32 characters, 0-9 and a-f), separated by spaces or commas. A player finds theirs in game under **Options > General**. Despite the key name these are EOS ids, not Steam ids; invalid entries are dropped with a log line. |
| `LONGVINTER_PVP` | `true` | `PVP` | Players can hurt each other and raid |
| `LONGVINTER_TENT_DECAY` | `true` | `TentDecay` | Bases decay without upkeep |
| `LONGVINTER_MAX_TENTS` | `3` | `MaxTents` | House slots per player without prestige (1-50) |
| `LONGVINTER_SAVE_MINUTES` | `2` | `SavingInterval` | Autosave interval in minutes (1-30), written in seconds. Checked: 60 s gave a `SAVING GAME!` every 60 s, the default 300 s every 5 minutes. |

How each was checked: the server writes the values it loaded into
`Saved/SaveGames/ServerSettings-Backup.sav` (a GVAS save) right after boot, and every value above
read back from it (name, MOTD, website, tag, admin ids, password; `MaxPlayers` 12 and `MaxTents` 5
as int properties; `PVP`/`TentDecay` true show as bool properties and are left out at false).
The tag key is `ServerTag`: the stock `Game.ini.default` writes `Tag=`, which the server ignores
(the save kept `None`). Name and session also show in the log (`CreateSession: Creating session
with name '<name>'`). What PvP, decay, tent slots and the admin list do in play needs a client.

Fixed by `start.sh` (not offered): `CoopPlay=false`, `CheckVPN=false`, `ChestRespawnTime=900`,
`Hardcore=false` and its multipliers, `DisableWanderingTraders=false`, `DefaultPrestigeLevel=1`,
`SaveBackups=false` (BipOps snapshots the world itself) and `RestartTime24h=-1` (no daily
restart; the server wrote -1 back to its settings save, and a 31-minute run across 17:00 UTC did
not restart). Should the server exit by itself with status 0, `start.sh` starts it again.

The join password is in `Game.ini` (mode 600) and in `ServerSettings-Backup.sav`, never in the
log or on the command line; `start.sh` masks it in its output anyway.

## Epic Online Services

The install's `Longvinter/Saved/Config/LinuxServer/Engine.ini` carries the game's own EOS client
id and secret (`[EpicOnlineServices] DedicatedServerClientId/Secret`). `start.sh` copies it into
the user dir at every start. No account or key of our own is needed: the server logs
`CreateSession: Successfully created session '<name>'` and `Session started succesfully` on
every boot. Harmless at boot: an EOS AntiCheat `GameStatus` 403 (`missing
anticheat:authenticateForAnyUser`) and HTTP errors from the game's own web API
(`api.uuvana.com ... houseData`).

## Data and backups

The depot ships its own `Longvinter/Saved/` (a 2022 log and stale `SaveGames/*.sav` files), and
SteamCMD `validate` at every start would write those back over a world kept there. `start.sh`
passes `-UserDir=/game/longvinter`, so config, saves, logs and the EOS cache go there instead. The
backupdir is `/game/longvinter` (logs, `PersistentDownloadDir/` and `Intermediate/` excluded):

- `Saved/SaveGames/All{Placeables,Chests,Farmables,PlayerVendors,Players,Teams}*.sav`,
  `HomeSavesList.sav`, `ShipmentTimes.sav`, ban/report lists: the world
- `Saved/SaveGames/ServerSettings-Backup.sav`: the settings the server loaded
- `Saved/Logs/`: `Longvinter.log` (followed by `start.sh`), `AdminPanelServer-<date>.log`,
  `AdminAudit/*.jsonl`

## Stop and save

The world autosaves every `LONGVINTER_SAVE_MINUTES` minutes (default 2, 1-30; written as
`SavingInterval` in seconds, the game's own default is 300). The first save comes about one
interval after the boot. The log shows
`SAVING GAME!`, one `DONE SAVING N <kind>` line per file group and `SAVING DONE!`, and
`AdminPanelServer-<date>.log` records `Action: Game saved`. There is no console, RCON or other
command port to ask for a save.

A stop does **not** save. SIGTERM (the container stop) and SIGINT (the console Ctrl-C the
Pterodactyl egg sends) both end the server in about 3 s (`Engine exit requested`, exit 143 or
130) without a `SAVING GAME!` line and without touching any file in `SaveGames/` (checked by
mtime before and after `docker stop`, twice). So a stop, like a crash, loses at most one autosave
interval: 2 minutes by default. The whole stop with the stop backup takes about 5 s (4.4-5.1 s in
5 stops). The autosave files do load again: a second start logs `LOADING DONE!` with no `Failed
to read file` lines (a new world logs those once, before its first save), and a backup restored
over corrupted saves (`POST /api/backups/latest.0/restore`, 6 s) brought back byte-identical
files that the relaunched server loaded.

An empty server still writes its world files on every autosave (`DONE SAVING 0 PLACEABLES`,
...), so this was measurable without a player; what a save holds after real play needs a client.

## Readiness and players

Ready is `GI_AdvancedSessions_C_<n>] Session started succesfully` (the game's own spelling),
logged about 20 s after launch once the map is loaded and the EOS session is created and started.
No query port answers and no join line has been seen yet, so `metrics.strategy` is `none`
(ready-only: no player count, no `server_ready`, idle shutoff stays off). A real join should
show a line in `Longvinter.log` or `AdminPanelServer-<date>.log`; switch to `logregex` once one
is seen.

## Gotchas

- `-Port` sets the game port (the wiki also names `-GamePort`; `-Port` was tested).
- Running from `/game` itself is fine (unlike The Front): every boot (3 clean installs from
  empty volumes, 3-4 minutes each to ready at the test write cap, plus 6 restarts) loaded
  `/Game/Maps/LongvinterIsland`.
- An empty server used about 2.5 GB of memory and 0.27 vCPU on average over 31 minutes and did
  not exit by itself.
- libcurl prints about 30 `LogHttp: Warning: ... libcurl info message cache` lines for every call
  the game makes to its web API; `start.sh` drops them from the followed log.
