# Chivalry: Medieval Warfare Server

Native 32-bit Linux dedicated server for Chivalry: Medieval Warfare (Unreal Engine 3 / UDK).
Installed with anonymous SteamCMD (app `220070`, about 1.3 GB). Clients use app `219640`.
The public branch of both apps is the final 2020 release (server build 5216959, client build
5216971, both built 2020-06-26), so the Linux server matches the current client.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=chivalry \
  -e CHIVALRY_SERVER_NAME="BipOps Chivalry Server" \
  -e CHIVALRY_MAX_PLAYERS=32 \
  -e CHIVALRY_ADMIN_PASSWORD=changeme \
  -p 7777:7777/udp \
  -p 7779:7779/udp \
  -v /path/to/chivalry/game:/game \
  -v /path/to/chivalry/backups:/backups \
  justmiles/bipops
```

## Ports

| Port  | Protocol | Variable              | Description                                   |
| ----- | -------- | --------------------- | --------------------------------------------- |
| 7777  | UDP      | `CHIVALRY_PORT`       | Game port (`-Port=`)                          |
| 7779  | UDP      | `CHIVALRY_QUERY_PORT` | Steam query port (`-QueryPort=`)              |
| 27960 | TCP      | _(fixed)_             | Remote console. Do not publish (see below)    |

The server registers with Steam and advertises both its game and query port numbers (Steam's
`GetServersAtAddress` lists `<ip>:7779` with `gameport 7777`), so publish each one on the same
number outside and inside. Nothing else binds a UDP port. Each container has its own network
namespace, so two servers on one host do not clash as long as their published ports differ.

## Environment Variables

| Variable                   | Default                  | Description |
| -------------------------- | ------------------------ | ----------- |
| `CHIVALRY_SERVER_NAME`     | `BipOps Chivalry Server` | Name in the server browser (`ServerName`) |
| `CHIVALRY_MAX_PLAYERS`     | `32`                     | Player slots (`MaxPlayers`) |
| `CHIVALRY_PASSWORD`        | _(empty)_                | Join password (`GamePassword`). Empty = open server |
| `CHIVALRY_ADMIN_PASSWORD`  | _(empty)_                | Admin password (`AdminPassword`) for `adminlogin` in the game, and the remote console password. Empty = a random password per launch (nobody can log in as admin) |
| `CHIVALRY_MAP`             | `AOCTO-Hillside_P`       | Starting map: a map file name from the install, e.g. `AOCTD-Frigid_p` (case-insensitive). An unknown name falls back to the default with a warning |
| `CHIVALRY_MAP_ROTATION`    | _(stock rotation)_       | Comma-separated map file names (`Maplist`). Unknown names are skipped with a warning. Empty = the 20-map stock rotation |
| `CHIVALRY_PORT`            | `7777`                   | Game port |
| `CHIVALRY_QUERY_PORT`      | `7779`                   | Steam query port |
| `CHIVALRY_EXTRA_ARGS`      | _(empty)_                | Extra launch arguments |

The game mode comes from the map's prefix: `AOCTO` Team Objective, `AOCTD` Team Deathmatch,
`AOCFFA` Free for All, `AOCLTS` Last Team Standing, `AOCKOTH` King of the Hill, `AOCCTF` Capture
the Flag, `AOCDuel` Duel. The install has 123 playable maps (`<prefix>-<name>_p.udk` under
`UDKGame/CookedPCServer`, sublevels excluded); the training map `AOCTUT-TrainingCamp_p` is
left out of the platform's list. `MapListIndex` is the rotation position of the current map:
a map change loads entry `MapListIndex + 1` and the server writes the new position back.
`start.sh` points it at the starting map (or at the last entry when the starting map is not
in the rotation), so the first map change goes to the map after it.

## Settings file

`start.sh` launches with `-configsubdir=bipops -nohomedir`. Without `-nohomedir` the server
keeps its config in `~/.local/share/TornBanner/Chivalry`, which a container restart loses. With
it, the folder is `/game/UDKGame/Config/bipops`, which is also the backup directory.

On the first start (no `PCServer-UDKGame.ini` yet) `start.sh` runs the server once on the
default map until it has generated the folder (23-26 ini files, a few seconds), stops it, and
then merges the settings. Do not seed the folder by hand: with only a copy of the stock
`PCServer-UDKGame.ini` in it, the server aborts (SIGABRT) within 2 seconds, and under s6 one
such abort also deleted the server binary and `steam_appid.txt` from `Binaries/Linux` while
SteamCMD still reported the app as fully installed (a validate brings them back). On every start
`ini-merge.py` writes only the managed keys (`ServerName`, `MaxPlayers`, `GamePassword`,
`AdminPassword`, `Maplist`, `MapListIndex`) into the file in place, so keys the server writes
itself (the ban list `BannedIDs` in `[Engine.AccessControl]`) and hand edits of other keys are
kept. The file must stay readable by the `bipops` user: a root-owned copy with mode 600 makes
the server silently run on built-in defaults (name "Chivalry Server", 32 slots, no passwords).

## Startup and readiness

The server needs `steam_appid.txt` (`219640`) next to its binary, and the 32-bit
`steamclient.so` from SteamCMD on `LD_LIBRARY_PATH` or in `~/.steam/sdk32`. Without
`steam_appid.txt` the game port opens but the server never logs on to Steam, never binds the
query port and never lists. The `[S_API FAIL] SteamAPI_Init() failed` line at boot is the
client API and is harmless.

The Linux server writes no log file (no `-log` support in this build) and prints only Steam's
startup lines, so there is no ready line. svc-metrics uses `a2s` on the query port: A2S answers
once the map is loaded, and the reply carries the player count (bots in their own field,
excluded with `exclude_bots`).

## Remote console

The game's own remote console (Torn Banner RCon protocol: 2-byte type, 4-byte length, big
endian; login is the SHA-1 of the admin password plus the server's challenge, as upper-case
hex) listens on TCP 27960 on all interfaces inside the container, with `AdminPassword` as its
password. It works (tested 2026-12-28: login, `CHANGE_MAP`, `ROTATE_MAP`; `BAN_PLAYER` for a
player who is not on the server writes nothing), but it is a fixed port with no switch, so it is
never published. An EMPTY admin password lets anyone log in, and other containers on the host
can reach the container's IP, so `start.sh` sets a random 48-hex-digit admin password per launch
when `CHIVALRY_ADMIN_PASSWORD` is empty. The test client for it is a few lines of Go: 6-byte
header (type, data length), strings as a 4-byte length plus UTF-8, PASSWORD is type 2,
CHANGE_MAP 11, ROTATE_MAP 12; the server sends SERVER_CONNECT_SUCCESS (1), then MAP_CHANGED (9)
and one MAP_LIST (10) per rotation entry. A wrong password just closes the connection. Admins use
`adminlogin <password>` in the game console.

## Stop, backups and restarts

There is nothing to save: matches are not persistent, and the settings are written before the
launch. The server exits at once on TERM. A restart ends the match in progress. Backups cover the
settings and bans folder (`/game/UDKGame/Config/bipops`).

Deadliest Warrior and Steam Workshop mods are not supported.
