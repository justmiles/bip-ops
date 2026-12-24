# RuneScape: Dragonwilds Server

Native Linux dedicated server for RuneScape: Dragonwilds (Unreal Engine 5), installed with
anonymous SteamCMD (app `4019830`). Official guide:
<https://dragonwilds.runescape.com/news/how-to-dedicated-servers>.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=dragonwilds \
  -e DRAGONWILDS_OWNER_ID=<your 32-character Player ID> \
  -e DRAGONWILDS_SERVER_NAME="BipOps" \
  -e DRAGONWILDS_WORLD_NAME="My Dragonwilds World" \
  -e DRAGONWILDS_ADMIN_PASSWORD=change-me \
  -p 7777:7777/udp \
  -v /path/to/dragonwilds/game:/game \
  -v /path/to/dragonwilds/backups:/backups \
  justmiles/bipops
```

## Ports

| Port | Protocol | Variable           | Description                         |
| ---- | -------- | ------------------ | ----------------------------------- |
| 7777 | UDP      | `DRAGONWILDS_PORT` | Game traffic (clients connect here) |

The server advertises itself through Epic Online Services with its public IP and this port, so
publish it on the same external port. No query or beacon port is bound (checked on 1.1.0.3).

## Environment Variables

| Variable                       | Default        | Description                                                                                                  |
| ------------------------------ | -------------- | ------------------------------------------------------------------------------------------------------------ |
| `DRAGONWILDS_OWNER_ID`         | _(required)_   | Your Player ID: 32 letters and digits, shown at the bottom of the in-game Settings menu. The owner can ban and unban anyone. |
| `DRAGONWILDS_SERVER_NAME`      | `BipOps`       | Server name, max 16 characters (shown as "Created By" in the world list)                                      |
| `DRAGONWILDS_WORLD_NAME`       | `BipOps World` | Default world name, max 32 characters. Players search this exact, case-sensitive name in the Public tab       |
| `DRAGONWILDS_ADMIN_PASSWORD`   | _(generated)_  | Opens Server Management (Pause Menu > Settings) in game. If empty, one is generated into `/game/.dragonwilds-admin-password` |
| `DRAGONWILDS_WORLD_PASSWORD`   | _(empty)_      | Join password. Overrides any password stored in the world                                                     |
| `DRAGONWILDS_MAX_PLAYERS`      | `6`            | Player cap, 1-6                                                                                               |
| `DRAGONWILDS_AUTOSAVE_MINUTES` | `2`            | World autosave interval (`dom.StateSaveFrequencyMins`, stock value 5). See "Saves" below                       |
| `DRAGONWILDS_EXTRA_ARGS`       | _(empty)_      | Extra command line arguments                                                                                  |

These settings live in `RSDragonwilds/Saved/Config/LinuxServer/DedicatedServer.ini`, section
`[/Script/Dominion.DedicatedServerSettings]`. `start.sh` updates only its own keys in place on every
start; the server writes `ServerGuid`, `PlatformPolicy` and the `AdminList` of players who used the admin
password to the same file, and those are kept. Edits made while the server runs are lost.

Without an owner id the server boots, logs "Dedicated Server cannot continue due to
DedicatedServer.ini configuration" and never opens a world. `start.sh` checks the format first and
exits with an explanation. The server does not check that the id belongs to a real player: a
wrong but well-formed id starts a world that nobody owns.

## Saves

- Worlds are in `/game/RSDragonwilds/Saved/SaveGames/<world name>.sav`. On start the server loads the
  save matching `DRAGONWILDS_WORLD_NAME`, or creates and saves a new world under that name
  ("No save found for configured world [...]; creating it"). To use an existing world, upload its
  `.sav` to `SaveGames/` and set the world name to its name.
- **The server does not save on stop.** SIGTERM shuts the engine down cleanly but writes no save
  (checked: save mtime unchanged after `docker stop`), and there is no console or RCON to request one.
  Progress since the last autosave is lost. Autosave runs whether or not anyone is online: the first
  one about 5 minutes after start, then every `DRAGONWILDS_AUTOSAVE_MINUTES` (default 2). So a stop
  loses at most 2 minutes of play, or up to 5 minutes right after a start (measured with a 1-minute
  interval: saves at +5:09 and +6:09). Each save keeps the previous one as `<world>.sav.backup`.
- Backups (`backupdir`) cover `/game/RSDragonwilds/Saved`: the saves, `DedicatedServer.ini` and
  `ServerModerationData.json` (bans). `PersistentDownloadDir/` (EOS cache), `SpudCache/`, `Logs/` and
  `Crashes/` are excluded (`backupexcludes`) and left in place on restore.

## Metrics

`strategy: none`. There is no RCON, no Steam A2S (the server lists through Epic Online Services) and no
join/leave log lines captured from a real client yet, so the player count is not reported and the server
is exempt from idle auto-shutoff. Boot is complete at `LogNetworkMatchmaker: START SESSION - Success`,
about 10 seconds after launch.

## Resources

Idle with an empty world: about 700 MiB RAM and under 5% of one core. The official guidance is
2 GB plus 1 GB per player (8 GB for 6 players). The install is about 5.1 GB.

## Notes

- The server must run the same version as the clients; it updates on every container start.
- Harmless startup noise: `LogStringTable` warnings, `LogBinkMoviePlayer` errors, `Navmesh bounds are
  too large`, `ServerModerationData.json doesn't exist` (until someone is banned).
- Joining: Worlds > Public tab, search the exact world name. LAN players use the Direct tab with the
  server's address.
