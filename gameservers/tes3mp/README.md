# TES3MP (Morrowind multiplayer)

Dedicated server for [TES3MP](https://github.com/TES3MP/TES3MP), the multiplayer version of the
open source OpenMW engine for The Elder Scrolls III: Morrowind. Friends play the whole game together
in one world. It runs the official Linux server package of release **0.8.1** (OpenMW 0.47, the
newest release; nothing newer exists as of 2026-12-31) with the project's own server scripts
(CoreScripts). `install.sh` downloads it from the project's GitHub releases; no game files are part
of the image or of the install.

**Players need their own copy of Morrowind** (Steam or GOG, with Tribunal and Bloodmoon: the Game of
the Year edition) and the free **TES3MP 0.8.1** client from
https://github.com/TES3MP/TES3MP/releases/tag/tes3mp-0.8.1. Client and server must be the same
version: any other version is refused with "Version mismatch". No account outside the server is
needed: players join by address and create a character name and password on the server.

## Licences

| Part | Licence | Notes |
|------|---------|-------|
| TES3MP / OpenMW code (server and client) | GPL-3 plus "Additional Terms" (`LICENSE`) | The additional terms replace the GPL's warranty and liability sections, add an indemnity clause, and say the licence grants no right to the project's or anyone's name, logo or trademarks. Nothing limits commercial use or paid hosting. |
| CoreScripts (server Lua scripts, `server/`) | MIT | includes dkjson (MIT) |
| Bundled server libraries | Boost 1.67 (Boost licence); LuaJIT from the image (MIT); CrabNet/RakNet (BSD) built in | |
| Client fonts | DejaVu (free, Bitstream Vera derived), Russo One (SIL OFL 1.1) | not on the server |
| Client libraries | OpenSceneGraph, MyGUI, Bullet, SDL2, OpenAL Soft, FFmpeg, x264/x265, libvpx, unshield | LGPL/GPL/BSD/zlib/MIT; no non-commercial terms |

No file in the server package or the client is under non-commercial terms. The server holds no
Bethesda file. The players' Morrowind files stay on their machines under Bethesda's own licence;
TES3MP only reads them. Names: "The Elder Scrolls" and "Morrowind" are Bethesda/ZeniMax trademarks
and the TES3MP licence grants no right to the TES3MP logo, so the catalog uses neither as art.

## Morrowind files

The server runs with no Morrowind file (checked: install, world creation, joins, saves). It only
compares a list of names and CRC32 checksums that each client reports for its data files with
`requiredDataFiles.json`. The stock list is kept and restored at every start: `Morrowind.esm`,
`Tribunal.esm`, `Bloodmoon.esm` of the English or Russian edition (the German and French editions
have translated content that does not sync). A player with another edition or with extra mods is
refused with a list of the differences. `TES3MP_ENFORCE_DATA_FILES=false` accepts any list; players
whose files differ then see different worlds. The check is not a security measure (the client
reports its own checksums).

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `TES3MP_PORT` | `25565` | UDP port inside the container |
| `TES3MP_PASSWORD` | _(empty)_ | Join password (up to 64 characters, trimmed; control characters dropped). Refused passwords are hidden in the log. |
| `TES3MP_MAX_PLAYERS` | `8` | Player slots (1-64) |
| `TES3MP_MAX_CLIENTS_PER_IP` | `3` | Connections allowed from one IP address (1-64), e.g. friends in one house |
| `TES3MP_ADMIN_PASSWORD` | _(empty)_ | Lets a player type `/bipopsadmin` in chat and enter this password to become the server owner (rank 3, remembered in their account). Empty: the claim is off. Up to 64 characters. |
| `TES3MP_DIFFICULTY` | `0` | Game difficulty, -100 to 100 |
| `TES3MP_ALLOW_CONSOLE` | `false` | Lets players open the in-game console (cheats) |
| `TES3MP_ALLOW_BED_REST` | `true` | Resting in beds |
| `TES3MP_ALLOW_WILDERNESS_REST` | `true` | Resting outside beds |
| `TES3MP_ALLOW_WAIT` | `true` | Waiting (passing time) |
| `TES3MP_PASS_TIME_WHEN_EMPTY` | `false` | The world clock runs while nobody is on |
| `TES3MP_ENFORCE_DATA_FILES` | `true` | Refuse players whose data files differ from the list above |

Settings go into the server's settings file and into a JSON file read by our server script
(`scripts/bipops.lua`); no value is ever written into Lua source. Only settings shown to take effect
on a running server are offered. The rest of CoreScripts' `config.lua` keeps its upstream defaults:
shared journal, faction ranks and topics; respawn at the nearest Imperial shrine or Tribunal temple;
5 days of jail as the death penalty. Custom scripts and mods are not offered.
The public server list (master server) is always off: it would list the container's port, not the
outside one, so the server name setting has no use and is not offered.

## Ports

| Port | Protocol | Use |
|------|----------|-----|
| `25565` | UDP | Game (RakNet). Any outside port works; players enter the outside one. |

## Data

- `/game/tes3mp`: the program (replaced on an update).
- `/game/tes3mp-data/data` (backupdir): the world as CoreScripts JSON: `player/` (accounts: name,
  salted password hash, character), `cell/`, `world/`, `recordstore/`, `map/`, `banlist.json`.
- `/tmp/tes3mp` (not kept): settings file, the server's own log copy, the run copy of the scripts.

**Passwords.** The game client hashes a typed password (SHA-256 three times) before sending it; the
server stores a salted SHA-256 of that. After 5 wrong passwords on one connection our script kicks
the player (CoreScripts alone allowed over 1,000 guesses in 30 s). Players should still not reuse a
password from anywhere else: whoever runs a server can log what its clients send.

**Admins.** The first player is not an admin. With `TES3MP_ADMIN_PASSWORD` set, a logged-in player
types `/bipopsadmin`; a password dialog opens (hashed by the client, never in the log); the right
password makes them server owner (3 tries per connection). The owner can then promote others with
CoreScripts' `/addadmin` and `/addmoderator`. Changing the admin password does not remove an owner.

**Stop.** On SIGTERM the server calls `OnServerExit`; `bipops.lua` saves every logged-in player,
loaded cell, the record stores and the world, then the server exits (about 0.3-0.7 s). CoreScripts
also saves most changes as they happen. A crash (a Lua error stops the server) loses only what was
not saved yet; start.sh starts it again within 5 s.

## Ready and player count

`bipops.lua` writes the number of connections that passed the join checks (logged in or still at
the login dialog) to `/tmp/tes3mp/status.json` every 5 s and on every connect, disconnect and kick.
Once that file exists and the UDP port is bound, start.sh prints `[bipops] TES3MP server ready`; it
prints `[bipops] Players online: N` on a change (polled every 30 s) and every 10 minutes
(svc-metrics strategy `logregex`). Server output starting with `[bipops` is indented.

## Resource use (0.8.1, measured)

Empty server: about 25 MB for the whole container (the server itself about 10 MB RSS) and about
10% of one core. The players' clients simulate the world; the server relays and stores.

## Tested (2026-12-31, JUST-151)

With a protocol-level test client (RakNet + TES3MP 0.8.1 packets, no Morrowind files):
join, register, character creation end, login with the account after a restart; wrong, missing and
line-break join passwords refused and hidden in the log; other version refused; other edition and
extra mods refused, accepted with the check off; slot limit (3rd of 2 refused); 3-per-IP limit (4th
refused); difficulty, console, bed rest, wilderness rest and wait as sent to the client; pass time
when empty on and off; owner claim (wrong, right, remembered after a restart); 5-try login limit;
player count 1/3/0; save on stop of a world change held only in memory; stop backup equal to the
live files; API backup and restore; two servers on one host on different outside ports; 3 clean
installs; 30 minutes idle.

## Docker run example

```bash
docker run -d --name tes3mp \
  -p 25565:25565/udp \
  -v tes3mp-game:/game -v tes3mp-backups:/backups \
  -e BIPOPS_GAMESERVER=tes3mp \
  -e TES3MP_PASSWORD=changeme \
  -e TES3MP_ADMIN_PASSWORD=ownersecret \
  justmiles/bipops:latest
```

Players: in the TES3MP 0.8.1 folder, edit `tes3mp-client-default.cfg`: under `[General]` set
`destinationAddress` to the server's IP, `port` to its port and `password` to the join password,
then start `tes3mp`.
