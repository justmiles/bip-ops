# Alchemy Factory

Alchemy Factory dedicated server (Steam app 4550060, "experimental", anonymous SteamCMD, about
520 MB, Windows build run under distro Wine). The game itself is Steam app 3669570. UE 5.7,
Steam game server API (anonymous game server login), Steam sockets. Checked on 2026-12-29 on build
27309505 (game version 1.1.5035, released the same minute as client build 27309397; JUST-110). The
install is the full server (148 MB `AlchemyFactoryServer-Win64-Shipping.exe`, not a stub), and no
product key, Steam login or other credential of ours is needed.

The install ships a vendor `README.md` and `start_server.bat` (`AlchemyFactoryServer.exe -log`);
`start.sh` runs the shipping exe in `AlchemyFactory/Binaries/Win64` directly.

## Run

```sh
docker run -d --name alchemyfactory \
  -e BIPOPS_GAMESERVER=alchemyfactory \
  -e ALCHEMY_SERVER_NAME="My Alchemy Factory" \
  -p 9877:9877/udp -p 9878:9878/udp \
  -v alchemy-game:/game -v alchemy-backups:/backups \
  justmiles/bipops
```

## Ports

| Port     | Variable             | Purpose |
| -------- | -------------------- | ------- |
| 9877/udp | `ALCHEMY_PORT`       | Game port (`server_port`, `-Port=`) |
| 9878/udp | `ALCHEMY_QUERY_PORT` | Steam query port (`query_port`, `-QueryPort=`): A2S and the Steam server list |

With `server_relay=0` (always set) the server logs on to Steam, then advertises
`<public IP>:<server_port>` with the port numbers it has inside the container, and its query port is
what the Steam master list (and so the in-game browser) reaches. Publish both ports with the same
number outside and inside. Measured with 19877/19878: the server binds both, logs
`join address: <ip>:19877`, and A2S reports game port 19877. Each container has its own ports, so
two servers on one host only need different published numbers.

## Settings

`start.sh` writes `/game/.bipops/ServerConfig.ini` (section `[ServerSettings]`, mode 600, outside the
install, passed with `-ServerConfig=`) at every start, so an old or stock file never wins.

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `ALCHEMY_SERVER_NAME` | `BipOps Alchemy Factory` | Server list name (`server_name`). The server keeps the first 31 characters, so `start.sh` cuts there too. Quotes, backslashes and control characters are dropped |
| `ALCHEMY_PASSWORD` | (none) | Join password (`server_password`). Quotes, backslashes, control characters or leading/trailing spaces stop the start with an error, so the server never runs with a different password |
| `ALCHEMY_ADMIN_PASSWORD` | (none) | Password for `/admin <password>` in the game chat (`admin_password`). Same character rules. Unset: a random 32-character one per start, never printed, so nobody can become admin |
| `ALCHEMY_MAX_PLAYERS` | `8` | Player slots (`max_clients`), 1-8; `0` means 8 |
| `ALCHEMY_PUBLIC` | `true` | List in the in-game server browser (`server_public`) |
| `ALCHEMY_PAUSE_WHEN_EMPTY` | `true` | Pause the world while nobody is on (`pause_when_empty`); the last player leaving triggers a save |
| `ALCHEMY_AUTOSAVE_MINUTES` | `5` | `5` or `10` (`autosave_mode` 1 or 2). Modes 0 (save only when players sleep) and 3 (never) are not offered |

Fixed: `server_relay=0`, `server_lan=0`, `max_admins=4`, `session_retry_seconds=15`.

What was checked on a running server:

- The server logs every value it loaded: `[ServerConfig] loaded: name=... public=1 port=9877
  queryPort=9878 lan=0 maxClients=8 maxAdmins=4 autosaveMode=1 pauseWhenEmpty=1
  sessionRetrySeconds=15 serverPwd=<set> adminPwd=...`. **It prints the admin password in clear**:
  `start.sh` masks it (`mask-secrets`, plus a sed for `RoomPwd=`/`Password=`/`AdminPwd=` values, the
  URL options a joining client sends in UE's `Login request:` line).
- Name: A2S and the Steam master list (`ISteamApps/GetServersAtAddress`) show it in the **map** field
  (the A2S name is the Steam id). `;`, `#`, `=`, `[`, `'` stay literal.
- Slots: A2S `0/8`. The server applies any value (100 gave `0/100`); there is no cap in the server,
  and hosting sources say 6-8, so 8 is the limit until a real client shows otherwise.
- Public: the server is in the Steam master list with `server_public=1` (the in-game browser reads
  that list through the Steam Web API); with 0 it logs `removed from Steam master server list`.
- Pause when empty: `[EmptyServerPause] no connected players, simulation paused` with 1, and with 0
  the in-game day count advances (`advertised game info updated: ... days=N`, every minute).
- Autosave: mode 1 saved 5 min after the start, mode 2 every 10 min (16:47, 16:57, 17:07); either
  mode also saves at each new in-game day (about every 16 min on an unpaused empty world).
- The password itself: the server logs only `serverPwd=<set>`, and A2S does not flag it (password 0,
  no `HASPWD` keyword seen), so whether it is enforced needs a real client.

## Joining

The server logs `[ServerConfig] join address: <ip>:<port> | join code: <code>` once, then
`join address: ... join code: ...` every minute. Players join in the game's multiplayer menu by:

- **address** `IP:port` (needs `server_relay=0` and the game port reachable),
- **join code**: base36 of the address with a type prefix (`P` + base36 of `ip << 16 | port` for a
  direct address; the binary's alphabet is `0-9A-Z`). It is the address, not a secret or a key: it
  stays the same as long as the public IP and port do, and it cannot skip the password (the client
  still sends `RoomPwd`). With `server_relay=1` it encodes `steam.<server steam id>:<port>` instead,
  and the anonymous Steam id changes at every start;
- **server list**, by name, when `server_public` is on.

## Saves, stop and backups

The world is `AlchemyFactory/Saved/SaveGames/NewGame_<id>/AutoSave0..2.sav` (three rotating slots;
about 7 KB for an empty world, uncompressed header with the `Day` int at offset 85). A start loads the
newest save of the existing world and never makes a new one over it (checked: the day count carried
over after a restart and after a restore). `backupdir` is the `SaveGames` folder.

**A stop does not save.** A console Ctrl+C (with a private Xvfb so Wine gives the server a console)
exits cleanly (`Engine exit requested (reason: ConsoleCtrl RequestExit)`, log closed) in about 1.5 s,
but writes nothing: the save files keep their autosave mtime. SIGINT without a display kills the
server at once. The only save command is `/save` in the game chat (admin). So a stop loses at most the
autosave interval of play while players are on; with `ALCHEMY_PAUSE_WHEN_EMPTY` on, the last player
leaving saves the world (`[EmptyServerPause] last player left, requesting world autosave`), so an
empty-server stop loses nothing. Measured: the whole stop with the stop backup took 1.5-3.1 s.

Restore checked through the API: corrupt the save folder, `POST /api/backups/latest.0/restore`; the
checksums matched the snapshot and the relaunched server reported the same day count.

## Readiness and players

The server logs `[ServerConfig] session created OK` when its Steam session exists (direct-IP joins
are blocked until that login), then loads the world about 2 s later (`[SaveLoadPerf]
DecodeSegmented`; a new world logs it before the session). `start.sh` prints `Alchemy Factory server
is ready` once both have happened. A failed session creation is retried every
`session_retry_seconds` (`CreateSession FAILED`, `retrying CreateSession in 15s`); ready waits.

Players: `strategy: none` for now. A2S answers on the query port (`0/8`), and the binary has
`BeltTDGameModeBase::FinishPlayerJoin, Unique ID: %s` / `::Logout` lines, but no join has been seen.
Switch to `a2s` (query port env `ALCHEMY_QUERY_PORT`) or `logregex` once a real client has joined.

## Resources

Idle, empty world, Wine: 0.93-0.96 GB memory and about 0.2 of one core (32 minutes sampled, world
unpaused). Disk: 520 MB install plus a ~1.3 GB Wine prefix. First start from an empty volume (at
the 15 MB/s test write cap): 97-159 s to ready (3 of 3).
