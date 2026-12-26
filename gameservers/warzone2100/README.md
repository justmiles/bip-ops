# Warzone 2100

This directory contains the scripts for running a Warzone 2100 dedicated multiplayer host using BipOps.

Warzone 2100 is open source and not on Steam. `install.sh` downloads the official Ubuntu 24.04
package from the project's GitHub release, checks its sha256 and unpacks it into
`/game/warzone2100` (about 450 MB). The image provides the three libraries the package needs that
Ubuntu does not ship by default (`libzip4t64`, `libprotobuf32t64`, `libphysfs1`).

The server runs `warzone2100 --autohost --headless`. The host itself only spectates (the game
requires it), so every player slot is for real players or AI.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=warzone2100 \
  -e WZ2100_MAP=Sk-Rush \
  -e WZ2100_SERVER_NAME="My Skirmish" \
  -p 2100:2100/tcp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players need Warzone 2100 **4.7.0** exactly (the netcode version changes with every release and
the host also checks that game data matches). Free download: <https://wz2100.net/>. Join with
Multiplayer > Join Game, then enter `<host>:2100` as the address.

## Required Ports

| Port | Protocol | Description                                       |
| ---- | -------- | ------------------------------------------------- |
| 2100 | TCP      | Game connection. Must be the same inside and out. |

The host advertises its game port to the public lobby (`wzlobby.wz2100.net`), and the lobby
connects back to check it. If the external port differs from `WZ2100_PORT`, the lobby rejects the
listing with `HOST_NOT_ACCESSIBLE` and players can only join by address.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

### Install

| Variable         | Default   | Description                                                                 |
| ---------------- | --------- | --------------------------------------------------------------------------- |
| `WZ2100_VERSION` | `4.7.0`   | Release to install. Players must run the same version.                      |
| `WZ2100_SHA256`  | _(empty)_ | sha256 of the `.deb` for a non-default version. The default is pinned.      |

### Match settings (autohost file)

`start.sh` writes `/game/wz2100/autohost/bipops.json` with `jq` on every start.

| Variable                  | Default           | Description                                                                                       |
| ------------------------- | ----------------- | ------------------------------------------------------------------------------------------------- |
| `WZ2100_SERVER_NAME`      | `BipOps Skirmish` | Game name in the lobby. A name the lobby refuses (any name containing "Warzone") is listed as `BipOps Skirmish` instead (see Notes). |
| `WZ2100_PASSWORD`         | _(empty)_         | Game password. Empty means none. Masked in the log.                                               |
| `WZ2100_MAP`              | `Sk-Rush`         | Map (its `level` name). The player count comes from the map; see the map list below.              |
| `WZ2100_MAX_PLAYERS`      | _(from map)_      | Only needed for a custom map whose player count cannot be read.                                    |
| `WZ2100_SIZE_MAX_PLAYERS` | _(none)_          | Player limit of the server size (set by the platform). A map with more slots falls back to `Sk-Rush` with a log line. |
| `WZ2100_AI_PLAYERS`       | `0`               | Slots filled with AI, counted from the last slot. At least one slot stays open for a human.       |
| `WZ2100_AI`               | `nb_generic.js`   | AI script: `nb_generic.js` (NullBot), `Cobra.js`, `bonecrusher/bonecrusher.js`, `semperfi.js`, `nexus.js`. |
| `WZ2100_AI_DIFFICULTY`    | `Medium`          | `Easy`, `Medium`, `Hard` or `Insane`.                                                             |
| `WZ2100_START_PLAYERS`    | _(human slots)_   | Humans needed before the match can start. Players still have to fill or close every open slot and ready up. |
| `WZ2100_SCAVENGERS`       | `0`               | `0` off, `1` basic, `2` ultimate.                                                                 |
| `WZ2100_ALLIANCES`        | `0`               | `0` free for all, `1` allow alliances, `2` fixed teams, `3` fixed teams without shared research.  |
| `WZ2100_POWER_LEVEL`      | `1`               | `0` low, `1` medium, `2` high.                                                                    |
| `WZ2100_BASES`            | `1`               | `1` no base, `2` small base, `3` advanced base.                                                   |
| `WZ2100_TECH_LEVEL`       | `1`               | Starting tech, `1` to `4`.                                                                        |
| `WZ2100_SPECTATOR_SLOTS`  | `2`               | Open spectator slots (the host's own seat is extra).                                              |
| `WZ2100_GAME_TIME_LIMIT`  | `0`               | Match time limit in minutes; `0` is none. The game's minimum is 30.                               |

### Server

| Variable                   | Default   | Description                                                                            |
| -------------------------- | --------- | -------------------------------------------------------------------------------------- |
| `WZ2100_PORT`              | `2100`    | TCP game port.                                                                         |
| `WZ2100_ADMIN_HASHES`      | _(empty)_ | Lobby admin player hashes (comma separated).                                               |
| `WZ2100_ADMIN_PUBLIC_KEYS` | _(empty)_ | Lobby admin public keys (base64, comma separated).       |
| `WZ2100_STATUS_SECONDS`    | `30`      | How often `start.sh` asks the command interface for the room status (player count).    |
| `WZ2100_RELIST_MAX`        | `3`       | Times in a row an empty room is reopened after a failed lobby listing.                 |
| `WZ2100_RELIST_SECONDS`    | `60`      | Wait before reopening the room after a failed listing (not a refused name).            |

A player shows their own hash and public key by typing `/me` in a game lobby (see the project's `doc/PlayerKeys.md`). Keys change when a player changes their name.

### Built-in maps

| Players | Maps |
| ------- | ---- |
| 2       | `Sk-Startup`, `Sk-HighGround`, `Sk-UrbanChasm`, `Roughness`, `Vision`, `DustyMaze` |
| 3       | `Gamma`, `Monocot` |
| 4       | `Sk-Rush`, `Sk-Rush2`, `Sk-Mountain`, `Sk-Basingstoke`, `Sk-LittleEgypt`, `Sk-Valley`, `Sk-GreatRift`, `Sk-RollingHills`, `Sk-FishNets`, `Sk-UrbanDuel`, `Sk-Pyramidal`, `Sk-cockpit`, `Sk-Urban-Chaos`, `DustyMaze-2v2`, `DustyMaze-FFA` |
| 5       | `Bloat` |
| 6       | `Melting`, `Entropy` |
| 7       | `Thales` |
| 8       | `Sk-Concrete`, `Sk-Gridlock`, `Sk-ThePit`, `Sk-Manhattan`, `Sk-Clover`, `Sk-MizaMaze`, `Sk-Bananas`, `Sk-Wheel`, `Sk-Ziggurat`, `Sk-YinYang`, `Sk-SandCastles`, `Sk-HideNSneak`, `Sk-BeggarsKanyon`, `Sk-cockate` |
| 9       | `WindFury` |
| 10      | `Emergence`, `WaterLoop` |

Custom maps go in `/game/wz2100/maps` (the `.wz` file); `start.sh` reads the player count from its
`.lev` file, or set `WZ2100_MAX_PLAYERS`.

## Notes

- **One process hosts one match.** When a match ends (a winner, everyone leaves, or the time
  limit), Warzone 2100 exits with code 0. `start.sh` then starts a new process, which opens a new
  lobby with the same settings ("Match ended; opening a new lobby"). Any other exit code stops the
  container so the platform sees the crash.
- **Matches are not saved.** A restart or stop ends the current match. The backup directory
  `/game/wz2100` holds the host identity (`multiplay/players`), the generated settings, custom maps
  and the game's own databases; `logs/`, `replay/` and `cache/` are excluded.
- **Stop:** `start.sh` traps SIGTERM and sends `shutdown now` over the command interface
  (`--enablecmdinterface=stdin`, fed from a FIFO); the server exits cleanly within a second.
- **Ready signal:** `WZEVENT: readyForJoins: tcp <port> ...`, printed once the port listens.
- **Player count:** every `WZ2100_STATUS_SECONDS` `start.sh` sends `status`; the server answers
  with a room status JSON line. The output filter replaces that line (it holds player IPs and
  keys) with `Players online: N` when the count changes. N counts humans in player and spectator
  slots, not the host's own seat and not players who left a running match.
- **Lobby name check:** the public lobby refuses some game names with `INPUT_VALIDATION_FAILED`
  ("Game name not acceptable. You will be banned from the server if you keep this up."), and
  bans hosts that keep sending one. Every name containing "Warzone" has been refused so far
  (`BipOps Warzone 2100`, `BipOps Warzone`); `BipOps Skirmish` is accepted. `start.sh` never sends
  a name containing "Warzone" or a name the lobby refused before (recorded in
  `/game/wz2100/lobby-rejected-names`): it hosts as `BipOps Skirmish` and logs
  `Lobby name: ...` with the reason. When the lobby refuses another name, the name is recorded and
  the still-empty room reopens once under `BipOps Skirmish`.
- **Lobby listing:** the game asks the lobby for a listing once, when it opens the room, and
  never retries. On success it prints `WZEVENT: lobbyid: <id>` and the filter adds
  `Listed in the public lobby as '<name>' ...`. On any other lobby error (`HOST_NOT_ACCESSIBLE`,
  no answer) `start.sh` reopens the room after `WZ2100_RELIST_SECONDS`, at most
  `WZ2100_RELIST_MAX` times in a row, and only while no player has joined it. A finished match
  resets the count.
- **Starting a match:** the game starts when every open player slot is filled (or closed by an
  admin) and every human is ready. A host with only AI never starts: at least one human must join.
- The game password is echoed by the `readyForJoins` event; the filter masks it.
