# DeadPoly

DeadPoly dedicated server (Steam app 2208380, anonymous SteamCMD, about 950 MB, Windows build run
headless under distro Wine). The game itself is Steam app 1621070. UE 5.6, Epic Online Services
through the Redpoint plugin, no Steam (`-nosteam`, as the vendor's `Server.cmd`). Checked on
2026-12-29 on build 27302904 (project version 0.6.8.3; the client's public build 27301374 came out
the same day; JUST-109). The install is the full server (330 MB
`DeadPoly/Binaries/Win64/DeadPolyServer.exe`; the 195 KB `DeadPolyServer.exe` in the root is a
launcher), there is no Linux build in the depot, and no key or login of ours is needed: the
developer's EOS client ships inside the game (`ClientId=xyza7891...`, `ProductName=DeadPoly`), and the
server signs in to EOS as a dedicated server by itself.

The install ships `READ ME FIRST.txt`, `Server.cmd` (installs five Amazon root certificates, then
runs `DeadPolyServer.exe -log -nosteam`) and a settings template in `DeadPoly/Saved/1 RENAME Config`.
The certificates are already in the image's CA store (Wine uses it); no HTTPS errors were logged.

## Run

```sh
docker run -d --name deadpoly \
  -e BIPOPS_GAMESERVER=deadpoly \
  -e DEADPOLY_SERVER_NAME="My DeadPoly" \
  -p 7777:7777/udp \
  -v deadpoly-game:/game -v deadpoly-backups:/backups \
  justmiles/bipops
```

## Ports

| Port     | Variable        | Purpose |
| -------- | --------------- | ------- |
| 7777/udp | `DEADPOLY_PORT` | Game port (`-Port=`), the only socket players use |

The server binds UDP `-Port` only (a query port 7778 that some templates pass is never opened; there
is no Steam query, A2S or RCON). It also opens UE's trace control on TCP 1985 inside the container,
which is not published. It lists itself with EOS under the public address EOS sees and its own port
number, so publish the port with the same number outside and inside. Each container has its own
network, so two servers on one host only need different published numbers.

## Settings

`start.sh` writes `DeadPoly/Saved/Config/WindowsServer/Game.ini` (section
`[/Game/DeadPoly/BP_Game.BP_Game_C]`, CRLF) and copies the vendor's `Engine.ini` template next to it
at every start, so an old file never wins.

| Variable | Default | Description |
| -------- | ------- | ----------- |
| `DEADPOLY_SERVER_NAME` | `BipOps DeadPoly` | Server list name (`ServerName`). Letters, digits, spaces, `-` and `_`, up to 50 characters; anything else (control characters included) becomes a space, with a warning. The vendor: "using special characters in your server name will usually make it not show up in the browser" |
| `DEADPOLY_MODE` | `PvP` | `PvP`, `PvE` or `NoRaid` (`Mode` 0/1/2; the vendor's Game.ini: `0=PvP 1=PvE 2=NoRaid`) |
| `DEADPOLY_MAX_PLAYERS` | `20` | Player slots (`PlayerSlots`), 1-50 (vendor: "Max is 50"); `0` means 20 |
| `DEADPOLY_ADMIN_IDS` | (none) | In-game IDs of admins, comma or space separated, one `Admins="<id>"` line each. Players find their ID in the Trust menu (top left of the inventory). IDs with characters other than letters, digits, `-` and `_` are dropped with a warning. Unset: nobody is admin |

Fixed:

- `Private=False`. A private server is not in the browser (players use direct connect) and kicks
  anyone not on an `Allowed="<id>"` list. Neither part could be checked without a game client, so
  it is not offered.
- `TravelOff=True`, a standalone server. With travel on (the template's `False`), players join and
  leave with their gear, so characters move between servers; the vendor: "Change to True to run a
  standard server where no one can join or exit with gear - CANNOT be changed after creating the
  server". It does not change maps or restart the server (one map, `GardenCity`; 30+ minutes idle
  without a map change or restart).
- `Banned="<id>"` lines (ban list) are not written: the game manages bans in its admin panel, and the
  list's effect could not be checked.

What could be checked on a running server: none of these values reaches the log (also not with
`LogRedpointEOS`/`LogOnline` at VeryVerbose), there is no query port, console or RCON, and the save
is Oodle-compressed. The server reads the file (UE rewrites it with `;METADATA=(Diff=true...)` and
keeps every key), and a name with a quote, a newline and `Mode=1` ended up as one sanitized
`ServerName=` line. Whether name, mode, slots and admins take effect needs a real client (the
in-game server list shows name, mode and slots).

## Joining

The EOS session (`CreateSession: Successfully created session 'Sesh'`) puts the server in the
in-game server list; players join from the list or with the game's direct connect option at
`IP:port`. There is no join password in this game.

## Saves, stop and backups

The world is `DeadPoly/Saved/SaveGames/Server/{Slot,Level}.sav` (EasyMultiSave, save slot `Server`
from `Engine.ini`), plus `Server_bak0/` (EasyMultiSave copies the previous save aside before each
save, so old files do not pile up). An empty new world is about 4.4 KB. A start loads the existing
world (`File integrity verified for: Server/Level`, `Save file is good to go!`, `Level loaded with a
total of N Actors`); a missing one logs `New world detected, starting a new save.`
`backupdir` is the `SaveGames` folder.

Autosave: every 5 minutes from the start, also on an empty server (`Auto-Backup successful:
Server_bak0/Slot`, `Slot Info saved`, `Auto-Backup successful: Server_bak0/Level`, `Level and Game
Actors have been saved`, ~0.15 s), followed by `There seems to be no sign of intelligent life
anywhere... Collecting garbage`.

**A stop does not save.** A console Ctrl+C kills the server at once with no shutdown lines and no
save, with or without a console (`wine`, `wineconsole`, with and without Xvfb), and so does SIGTERM.
The vendor's notes agree: "Do NOT just CLOSE the server without ensuring it has saved, or you're
risking data loss ... up to a 5 minute rollback". So a stop keeps what the last autosave wrote and
loses at most 5 minutes of play. The stop hook only waits (up to 8 s) while an autosave is being
written, then ends the server, so a stop never cuts a save in half.

## Readiness and players

Ready is `CreateSession: Successfully created session` (logged at the default verbosity), about
15 s after the world has loaded (`World loaded`); the server is then in the list and takes direct
joins. The game port is bound earlier, before the world loads.

Players: `strategy: none` for now. Unreal logs `LogNet: Login request: ?Name=<name> userId:
RedpointEOS:<id>` for a joining player, but no join has been seen, and the leave line
(`UChannel::Close: Sending CloseBunch ... UniqueId: RedpointEOS:<id>`) may come more than once per
player. Switch to `logregex` once a real join and leave log exists.

## Resources

Idle, empty world, Wine: 4.88-5.24 GB memory (slowly rising over the first 30 minutes, then flat)
and about 0.2 of one core (36 minutes sampled). Disk: ~950 MB install plus a ~1.3 GB Wine prefix.
A first start from an empty volume (at the 15 MB/s test write cap) took 242-277 s to ready (3 of 3);
a restart ~60 s.

Measured stops (TERM to done, stop backup included): 0.9-1.4 s; with a save marked as running, the
hook waited its 8 s bound and the whole stop took 9.0 s. Restore through the API (save corrupted
first): 1.3 s, checksums matched the snapshot, and the relaunched server loaded the world.
