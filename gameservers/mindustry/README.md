# Mindustry

Dedicated server for [Mindustry](https://mindustrygame.github.io/), the open-source factory and
tower defence game. It runs the project's own headless server, `server-release.jar` (plain Java,
~19 MB), from the project's GitHub releases (`github.com/Anuken/Mindustry`), not Steam;
`install.sh` downloads it at start when a newer stable build exists, so the game files are never
part of the image. Java (OpenJDK 25, headless) comes from devbox (`devbox.json`), like Minecraft.
Tested 2026-12-31 on build 160.9 (v8, released 2026-12-21, the newest stable).

No account is needed to download, to run the server, or to join it.

**Licence.** Mindustry is GPL-3.0 (`LICENSE` in the repository), which allows running it as a paid
hosting service. Checked 2026-12-31: neither the repository (README, LICENSE, CONTRIBUTING) nor
the website (mindustrygame.github.io) adds terms for the name, the art or servers. The public
server list is a file the makers keep by hand (`Anuken/MindustryServerList`); BipOps servers are
not on it, players join by address.

## Environment variables

| Variable | Default | Description |
|----------|---------|-------------|
| `MINDUSTRY_PORT` | `6567` | Game port, TCP and UDP (`config port`) |
| `MINDUSTRY_VERSION` | `stable` | `stable` follows GitHub's newest non-pre-release (checked at each start), or a build such as `160.9` |
| `MINDUSTRY_SERVER_NAME` | `BipOps Mindustry Server` | Name in the join list and server info (control characters dropped; game colour tags such as `[red]` work) |
| `MINDUSTRY_DESCRIPTION` | (empty) | Line under the name, at most 100 characters |
| `MINDUSTRY_MOTD` | (empty) | Message shown to each player on joining; `\n` is a line break |
| `MINDUSTRY_MAX_PLAYERS` | `16` | `playerlimit`, 1-100. A connection over the limit is closed at once (the server logs "IP marked as a potential DOS attack", its wording for this) |
| `MINDUSTRY_MODE` | `survival` | `survival` (waves), `sandbox` (free resources, waves on demand) or `pvp`. Used for a new game and for every map after a game over; a loaded save keeps its own rules until then |
| `MINDUSTRY_MAP` | `random` | New games only: a built-in map, `random` picks one that fits the mode. Survival and sandbox: Ancient_Caldera, Archipelago, Debris_Field, Domain, Fork, Fortress, Islands, Labyrinth, Maze, Molten_Lake, Mud_Flats, Shattered, Tendrils, Triad, Wasteland. PvP: Glacier, Passage, Veins (spaces or underscores, any case) |
| `MINDUSTRY_MAP_ROTATION` | `random` | After a game over: `random` (another built-in map for the mode) or `same` (the same map again) |
| `MINDUSTRY_PAUSE_WHEN_EMPTY` | `true` | `autoPause`: the game (and the wave timer) stops while nobody is online |
| `MINDUSTRY_VOTEKICK` | `true` | `enableVotekick`: players can `/votekick` |
| `MINDUSTRY_ADMIN_IDS` | (empty) | Comma-separated player IDs (24 characters ending in `==`) that become admins when they join. The list is the whole truth: other admins lose it at start |
| `MINDUSTRY_JAVA_ARGS` | (see start.sh) | Replaces the JVM options |

Invalid values fall back to the default with a warning in the log. Attack mode is not offered: no
built-in map has enemy cores for it (checked per map with the console). Mods, plugins, custom maps,
the whitelist and server-side rules are not offered. There is **no join password** in Mindustry:
anyone with the address can join (bans and vote kick are the tools).

Wave timer and difficulty: not offered. They live in the map's rules (and in each save), the
console has no command for them, and the server's global `rules.hjson` would also apply them to
maps they do not fit.

**Admins.** Mindustry ties admin to the player's ID plus a per-server key the client sends. Every
server a player has joined knows their ID; only this server knows the key. `start.sh` registers a
join hook: a listed ID that is not admin yet takes the key it brings at its first join; after that
the hook does nothing and the game itself makes only the same ID with the same key admin (also after
a restart or a restore, since the key is in `settings.bin`). So the listed player should join first,
before the address is shared. Taking an ID off the list and restarting drops its admin (and key), so
after a reinstall (new key) remove the ID, restart, add it back and join first again. A name is never
used (anyone can take a name). Players find their ID in the server log, which prints
`<name> has connected. [<ID>]` when they join.

## Ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 6567 | TCP + UDP | Game (TCP connect, UDP snapshots) and server info / LAN discovery |

The socket console (`socketInput`, TCP 6859) is switched off at every start. The server also
listens on UDP 20151, its fixed LAN-discovery multicast port (`Vars.multicastPort`); it is not
needed and not published, and two servers in their own containers do not clash on it. A different outside
port works (tested `-p 16567:6567` and `-p 26567:6567`, both TCP and UDP, two servers on one host,
each joined from outside the container).

## Docker run example

```sh
docker run -d --name mindustry \
  -p 6567:6567/tcp -p 6567:6567/udp \
  -v mindustry-game:/game -v mindustry-backups:/backups \
  -e BIPOPS_GAMESERVER=mindustry -e MINDUSTRY_PORT=6567 \
  -e S6_KILL_GRACETIME=15000 \
  -e MINDUSTRY_SERVER_NAME="My Mindustry Server" \
  justmiles/bipops:latest
```

## Files

| Path | Contents |
|------|----------|
| `/game/mindustry/server-release.jar` | The server, replaced as a whole on an update (`.bipops-version` holds the build) |
| `/game/mindustry-data/` | Working dir and **backupdir** |
| `/game/mindustry-data/config/settings.bin` | Server settings, admins, bans (the game's own binary file) |
| `/game/mindustry-data/config/saves/` | Exit saves `bipops-*.msav` (newest 3 kept) and autosaves `auto_*.msav` (newest 6) |
| `/game/mindustry-data/.world-version` | Newest build that ran this world |
| `/game/mindustry-data/broken/` | Saves that failed to load (newest 3 kept) |

The server's own log files are off (`config logging false`); the container log has everything.

## How it runs

- **Install.** `install.sh` reads the release from the GitHub API (`/releases/latest` for
  `stable`, which never returns a pre-release), downloads `server-release.jar` and checks it
  against the sha256 `digest` GitHub lists for the file, then checks the jar holds the server
  class, and renames it into place. Any failure (GitHub unreachable or rate-limited, bad digest)
  keeps the installed jar. A build older than the one that last ran the world is refused, in
  `install.sh` and again in `start.sh`.
- **Versions.** Clients must have the same build number (160); the revision (160.9 vs 160.8) does
  not matter. On 2026-12-31: Steam's last update note is "v8 Build 160", the iOS app is 8.160.9,
  F-Droid 160.9. itch.io and the GitHub release carry the same desktop builds.
- **Console.** Commands go to the server's stdin through a FIFO, one per line. Free text (name,
  description, MOTD, admin IDs) never goes on a command line: `start.sh` writes it to files in
  `/tmp/mindustry-run` (mode 700) and a one-line `js` call reads them with `Core.files`. A comma,
  `\n` or `exit` in a value stays text (tested: `Test, Server\n,host Fork` as the name and
  `Welcome, friends\nline two,exit` as the MOTD; nothing ran).
- **Start.** Settings are set at every start (`config ...`, `playerlimit`, `shuffle builtin`), then
  the newest save is loaded with `load <slot>` (exit saves and autosaves, newest first by mtime).
  A save that fails ("Failed to load save. Outdated or corrupt file.") is moved to `broken/` and
  the next one is tried. With no save, `host <map> <mode>` starts a new game, saved at once. The
  ready line, `[bipops] Mindustry server ready`, is printed when `Vars.net.server()` is true after
  the load or host (the game's "Server loaded. Type 'help' for help." comes before any map).
- **Stop.** SIGTERM kills the JVM at once with no save (tested: exit 143, no output). Java runs
  with TERM and INT blocked and `-Xrs`; the stop trap sends `save bipops-<time>`, waits for
  "Saved to ...", then `exit`. Measured on Archipelago (500x500) with 31,853 buildings placed: the
  game had exited after 2.5 s, the stop with its backup took 2.7 s in total, the exit save matched
  the stop backup (md5), and the next start loaded the same map at the same wave with the same
  buildings (22,836 building entities before and after).
- **Crash.** A KILLed server loses what happened since the newest save: an autosave every 5
  minutes while the game runs (no autosave while paused; nothing changes then). Tested: a cut
  newest save was moved to `broken/` and the next newest loaded.
- **Restore.** A restore replaces the whole data dir, so the restored snapshot's newest save wins
  over local autosaves (tested through the svc-metrics API: wave 7 with no buildings was replaced
  by the snapshot's wave 5 with its buildings).
- **Game over.** When the core falls (or a PvP team wins) the server shows the result for 12
  seconds and loads the next map in the configured mode (random or same); the new map is autosaved
  as soon as it loads, so a restart after a game over continues on the new map. The old game is
  gone. With `MINDUSTRY_PAUSE_WHEN_EMPTY=false` waves keep coming with nobody online and an empty
  survival server will lose its core.
- **Player count.** Every 30 s the manager runs `js "bipops-n-<nonce> " + Groups.player.size()`.
  The nonce is random per launch and never shown to players, and every server line starts with its
  `[MM-dd-yyyy HH:mm:ss]` stamp (player names and chat cannot contain a line break), so no player
  can fake the reply or a `[bipops]` line. The output filter prints `[bipops] Players online: N`
  on change and every 10 minutes. Proven with a headless client built from the server jar's own
  network classes: join, count 1, leave, count 0, a second player refused at a limit of 1.

## Memory and CPU

Measured in a 2 GB container: 360-380 MiB idle (heap ~30-75 MB) with a 500x500 map of 31,853
buildings; 450 MiB peak and up to 46% of one core with 13,120 buildings, 20 waves of enemies and
two players. The heap is capped at 75% of the container limit (`-XX:MaxRAMPercentage=75`).

## Startup time

A first start installs OpenJDK through devbox (nix) and then the jar: 250-265 s at the test
host's 15 MB/s write cap (3 of 3 clean installs from an empty volume), most of it nix copying the
JDK. The server itself is ready 2-5 s after Java starts. A container that keeps its nix store
(a restart) is ready in ~16 s.
