# BipOps - Agent Context

## Project Overview

BipOps is a **Docker-based game server management platform**. A single Docker image (`justmiles/bipops`) runs any supported game server, selected at runtime via the `BIPOPS_GAMESERVER` environment variable. It provides:

- **SteamCMD** for automatic game installation/updates
- **Wine + X11** for Windows-only game servers on Linux
- **s6-overlay** for process supervision and init ordering
- **rsnapshot** (via **ofelia** scheduler) for rotating backups
- **gomplate** for rendering config templates from environment variables

## Architecture

```
Container startup flow (via s6-overlay):
  /init (s6 entrypoint)
    ├── update-user       (oneshot) - Set UID/GID, create dirs, chown
    ├── update-steamcmd   (oneshot) - Update SteamCMD itself
    ├── update-game       (oneshot) - Install/update game via SteamCMD (depends on update-user, update-steamcmd)
    ├── configure-game    (oneshot) - Render gomplate config templates + rsnapshot.conf (depends on update-game)
    ├── svc-metrics       (longrun) - Reports boot phase and player count (depends on update-user only)
    ├── svc-x11           (longrun) - Xvfb or Xpra for games needing a display (depends on configure-game)
    ├── svc-ofelia         (longrun) - Cron-like scheduler for rsnapshot backups (depends on configure-game)
    └── /usr/bin/bip-ops  (CMD)     - Launches /gameservers/$BIPOPS_GAMESERVER/start.sh as `bipops` user
```

### Key Paths Inside the Container

| Path | Purpose |
|------|---------|
| `/gameservers/<name>/` | Game server definitions (copied from repo at build) |
| `/game/` | Game installation directory (SteamCMD installs here) |
| `/backups/` | Backup root; rsnapshot writes to `/backups/snapshots/` |
| `/etc/s6-overlay/s6-rc.d/` | s6 service definitions (copied from repo at build) |
| `/usr/bin/bip-ops` | Main entrypoint script |
| `/usr/lib/steamcmd/` | SteamCMD installation |

### Key Files in the Repo

| File | Purpose |
|------|---------|
| `Dockerfile` | Single-stage Ubuntu Noble image with Wine, SteamCMD, s6-overlay, gomplate, ofelia, Xpra |
| `bip-ops.sh` | Container CMD — validates `BIPOPS_GAMESERVER`, waits for X11 if needed, runs `start.sh` as `bipops` user via `s6-setuidgid` |
| `bip.sh` | Developer scratch file with example `docker run` invocations (not shipped in image) |
| `s6-overlay/` | s6-rc service definitions for init ordering and long-running services |
| `gameservers/` | Per-game configurations, scripts, and templates |

## When Adding New Game Servers to BipOps

### Required Files

Create the following in `gameservers/<NEWGAMESERVER>/`:

1. **`.bip-ops.yaml`** — game metadata:
   - **game**: Display name of the game server
   - **usewine**: `true` if the game is a Windows binary run via Wine, `false` for native Linux
   - **usex**: `true` if the game requires an X11 display (GUI), `false` for headless
   - **steamid**: Steam Application ID (used by SteamCMD `+app_update`)
   - **steambranch** (optional): Steam beta branch to install (`-beta <branch>`, e.g. `linuxbranch` for
     HumanitZ). The start-time update check compares the installed buildid with this branch's buildid
     (before JUST-100 it compared with `public`, so every start of a beta-branch game re-ran a full update).
   - **steamplatform** (optional): force SteamCMD's platform (`windows` or `linux`) instead of deriving it
     from `usewine`. For apps that list only Windows but ship a native Linux server in their depot
     (Myth of Empires: `LinuxPrivateServer/`). Run `ls` on a Windows install before reaching for Wine.
   - **backupdir**: Absolute path inside the container where game saves/data live (rsnapshot backs this up)
   - **backupexcludes** (optional): list of unanchored rsync patterns under `backupdir` to keep out of
     snapshots, e.g. `SpudCache/` (see `gameservers/dragonwilds`). Restore leaves those paths in place.
     Do not anchor them with a leading `/`: rsnapshot runs rsync with `--relative`, so an anchored
     pattern would have to repeat the full `/game/...` path and silently matches nothing.
   - **configs**: Key/value map of template source → rendered destination path
   - **metrics**: Block driving the `svc-metrics` sidecar (active player count + server-ready signal). See **Metrics (svc-metrics)** below. Omit the block or set `strategy: none` to leave the sidecar idle (with a `ready.log_pattern`, `none` still reports the boot phase from the log, without `server_ready`).

2. **`start.sh`** — launch script for the game server. Conventions:
   - Shebang: `#!/bin/bash` with `set -e`
   - `cd /game` first
   - For Wine games: `export WINEPREFIX="/game/.wine"` and set `SteamAppId`
   - Launch the game binary (native, or via Wine — see **Windows Runtime Strategy** below to pick the Wine build)
   - This script runs as the `bipops` user (not root) — `bip-ops.sh` handles the `s6-setuidgid`
   - Command-line flags and conditional logic can be driven by environment variables

3. **`config/<TEMPLATE>`** — gomplate template files for game configuration. Conventions:
   - Use `{{getenv "GAMESERVER_VAR" "default"}}` for all configurable values
   - Environment variable names follow the pattern `<GAMESERVER>_<SETTING>` (e.g., `PALWORLD_MAX_PLAYERS`, `ASKA_PASSWORD`)
   - For string values that need quoting in the output, use `{{printf "\"%s\"" (getenv "VAR" "default")}}`
   - A bipops-ui `type = "bool"` setting arrives as the text `true`/`false`. Never pass it raw into a
     Source/GoldSrc cvar (the engine reads `true` as 0). Map it:
     `{{if eq (getenv "X" "0" | strings.ToLower) "true" "1"}}1{{else}}0{{end}}` (see `gameservers/css/config/server.cfg`)
     The bipops-ui Docker build enforces this (`check-source-bools`) for every game pinned to a tag.
   - For comma-separated lists that need to expand into repeated keys, use `strings.Split` (see `gameservers/vein/config/Game.ini` for an example)
   - Templates are rendered by `configure-game.sh` using: `gomplate --file <template> --out <destination>`

4. **`README.md`** — documentation for the game server including:
   - All available environment variables with descriptions and defaults
   - Docker run example
   - Port mappings
   - Any game-specific notes

5. **`shutdown.sh`** (optional) — graceful shutdown script. If present, `bip-ops.sh` calls it on exit, after the game has stopped and the stop backup is done. Currently no game servers implement this, but the hook exists.

### Reference Examples

| Game | Wine | X11 | Type | Good example for |
|------|------|-----|------|-----------------|
| `palworld` | ✗ | ✗ | Native Linux | Complex gomplate template using `dict` + `range` for INI-style single-line config |
| `vein` | ✗ | ✗ | Native Linux | Multi-section INI config, comma-separated list expansion, steamclient.so symlinking |
| `aska` | ✓ | ✓ | Wine + GUI | Auto-detection of save IDs, properties-style config, `SteamAppId` export |
| `sonsoftheforest` | ✓ | ✓ | Wine + GUI | Simple JSON-style `.cfg` config, multiple config files |
| `subsistence` | ✓ | ✓ | Wine + GUI | Log file monitoring in background, minimal config |
| `theforest` | ✓ | ✓ | Wine + GUI | Simplest example, single config file |
| `enshrouded` | ✓ (GE-Proton) | ✓ | Wine + GUI | Opt-in GE-Proton Wine for CPU perf; lsteamclient disabled for headless Steamworks |
| `nightofthedead` | ✓ | private Xvfb | Wine + console | Console Ctrl+C stop (needs a display for the console), INI rebuilt from the stock file |
| `miscreated` | ✓ (GE-Proton) | ✗ | Wine + SQLite world | `WINE_CPU_TOPOLOGY` for a >64-CPU host, safe copies of a live SQLite world, self-restart loop |
| `cubicodyssey` | ✓ | ✗ | Wine + pty console | Console on a pty (`pty-run.py`) for unbuffered output, FIFO commands, stop on console `quit` |
| `voyagersofnera` | ✓ | private Xvfb | Wine + EOS, no save on stop | Settings INI rewritten per start, invite code hidden when a password is set, short autosave as the stop-loss bound |
| `terratechworlds` | ✓ | private Xvfb | Wine, JSON settings, no ready line | JSON settings edited in place with `jq`, synthetic ready line from start.sh (quiet level streaming) |
| `desynced` | ✓ | private Xvfb | Wine + `wineconsole`, command-line settings | Console Ctrl+C save for a console-subsystem exe, `winecon tail` output, TERM-ignored console tree, Steamworks redist (app 1007), escaped JSON settings |
| `soldat` | ✗ (32-bit native) | ✗ | FreePascal server on a pty, ini rewritten per start | Settings file rewritten from env with control characters dropped, player count polled over a binary admin protocol (bots excluded by IP), runtime-written lists kept outside the install |
| `alchemyfactory` | ✓ | private Xvfb | Wine UE 5.7, Steam sockets, INI rewritten per start, no save on stop | Settings file outside the install (`-ServerConfig=`), synthetic ready line from two log lines in either order, admin password random when unset |
| `deadpoly` | ✓ | ✗ | Wine UE 5.6 + Redpoint EOS, headless, no save on stop | Game.ini rewritten per start from a strict whitelist, stop hook that only waits out a running autosave |
| `swordsnmagic` | ✓ | ✗ | Wine UE 4.26, Steam, settings as the game's own env vars, no save on stop | Env vars checked and re-exported under the game's names (Game.ini removed), name checked against a game-written word list with a per-server default, relaunch on a refused name |
| `deadmatter` | ✓ | ✗ | Wine UE 5.2, Steam via the Steamworks redist, world saved per object | Game.ini rewritten per start plus the same values set in the world's saved session JSON with `jq`, ready line picked by log frame number, `ready.timeout` for a 10-15 minute boot |
| `factorio` | ✗ | ✗ | Native, vendor download (`steamid: 0`), JSON settings, saves on TERM | Checked download with sha256 and atomic swap, `stable` channel with a never-older-than-the-world guard, write-data outside the install, RCON with a per-launch password file |
| `vintagestory` | ✗ | ✗ | Native .NET, vendor download (`steamid: 0`), SQLite (WAL) world, saves on TERM | .NET runtime picked from the build's `runtimeconfig.json` and installed per channel with sha512, `stable` that never crosses a minor version, JSON settings merged in place with `jq`, consistent online copies of a live SQLite world for the backup, admins via console FIFO |
| `luanti` | ✗ | ✗ | Native C++, engine built from the tagged source in a Dockerfile stage, game from ContentDB (`steamid: 0`), four SQLite (rollback journal) databases, saves on TERM | Engine pinned by tag + commit in the image, game download checked with ContentDB's sha256, settings file rewritten per start with line-safe values, admin account pre-created with an SRP verifier so the name cannot be claimed, mawk log filter that turns the server's player list into a `count_pattern` line |
| `openttd` | ✗ | ✗ | Native C++, vendor CDN download (`steamid: 0`), console on a FIFO, no save on TERM | sha256 from the release manifest with atomic swap, ini keys set in place with line-safe values (`ini-set.py`), console commands paced one at a time (stdio-buffered stdin), stop by console `save` + `quit`, newest readable save picked with `openttd -q`, player count polled from `server_info` |
| `mindustry` | ✗ | ✗ | Java (devbox OpenJDK 25), GitHub release jar (`steamid: 0`), console on a FIFO, no save on TERM | sha256 from GitHub's release asset `digest`, free text passed to the console through files read by a `js` call (no command or log line injection), player count from a nonce-tagged `js` reply, stop by console `save` + `exit` with TERM blocked and `-Xrs`, newest loadable save picked with console `load` |
| `ddnet` | ✗ | ✗ | Native C++, ddnet.org download (`steamid: 0`), SQLite (WAL) ranks, clean exit on the first TERM | sha256 from the site's `sha256sums.txt`, config written as escaped quoted console commands (`ddnet-config.py`), ready and player count from the game's own UDP info request (`ddnet-info.py`), consistent online copies of a live SQLite database |
| `xonotic` | ✗ | ✗ | Native DarkPlaces, pinned release zip from dl.xonotic.org (`steamid: 0`), console on a FIFO, no save on TERM | Pinned version + sha512 with a resumable 1.24 GB download and a partial unzip, config as escaped console commands with `$` doubled, stop by console `quit` with TERM ignored, ready and players (clients minus bots) from the engine's `getinfo` reply, ban list kept outside the engine through a nonce-tagged console `echo` |
| `openra` | ✗ | ✗ | Native self-contained .NET 6, one GitHub release AppImage per game (`steamid: 0`), no world, settings file read before the command line | Pinned release + sha256 per AppImage with the release's .zsync SHA-1 as a second check, AppImage unpacked with its own runtime and cut to the server's files, password kept off the command line in the game's own settings file, ready and players from the game's LAN query (`openra-info.py`), in-container relaunch after a crash |
| `hypersomnia` | ✗ | ✗ | Native C++, newest signed AppImage from hypersomnia.io at each start (`steamid: 0`), no world, settings in JSON files that a runtime file overrides | SSH-signature check of a download (`ssh-keygen -Y verify`, pinned key), JSON written with an encoder and the game's own env vars stripped, "latest change wins" between the site and the in-game panel (`hypersomnia-config.py`), ready and players from the game's signed UDP heartbeat (`hypersomnia-info.py`), relaunch after an admin restart |
| `hurrycurry` | ✗ | ✗ | Native Rust, built from the tagged upstream source in a Dockerfile stage with a BipOps patch (`steamid: 0`, no install.sh), WebSocket game port, scoreboard JSON only, exits at once on TERM | Upstream server patched (`server.patch`) and its source offered in the MOTD (AGPL section 13), settings as an argument array, ready and players (chefs plus spectators, bots excluded) from a stdlib WebSocket client that reads what the game reads before it joins (`hurrycurry-info.py`), mawk log filter that drops the probe's own connection lines |
| `openrct2` | ✗ | ✗ | Native C++, GitHub release tarball cut down for headless (`steamid: 0`), plugin API instead of a console, no save on TERM | sha256 from GitHub's asset digest and the release's sha256sums.txt, release cut down and object images stripped, empty starting park made by a single-player plugin run, ini values escaped like the game's own writer, `local` server plugin on 127.0.0.1 for status/save/admin claim (strategy `http`), save inside an `interval.tick` hook, https park link pinned to a checked public address |
| `tes3mp` | ✗ | ✗ | Native C++ + LuaJIT, GitHub release tarball (`steamid: 0`), JSON world in the scripts' data folder, saves on TERM | Pinned release + sha256, program and world in separate dirs with a per-start run dir, settings to the engine's .cfg with line-safe values and to a server Lua script as JSON, our server script for count/ready file, save on exit and an owner claim through a client-hashed password dialog, log filter that hides refused passwords |

### Windows Runtime Strategy (distro Wine vs GE-Proton Wine)

For `usewine: true` games there are two runtime strategies. Pick per game; do **not**
standardize on GE-Proton (see trade-offs).

| Strategy | When to use | How |
|----------|-------------|-----|
| **distro Wine** (default) | Any Windows game whose performance is acceptable. This is the default — use it unless a game has a *demonstrated* problem. | Call bare `wine` / `wine64` (no `PATH` changes); `export WINEPREFIX="/game/.wine"`. |
| **GE-Proton Wine** (opt-in) | A specific title has a *measured* CPU/perf problem under distro Wine (e.g. Enshrouded's high CPU load). | Call GE-Proton's Wine binary directly: `/opt/${GE_PROTON_VERSION}/files/bin/wine64` — **not** `proton run`. See `gameservers/enshrouded/start.sh` for the reference implementation. |

GE-Proton Wine is the patched Wine build (wine-9.0 Staging + esync/fsync) shipped inside
the GE-Proton install; only its `files/bin/wine64` binary is used, not the `proton` wrapper.

**Critical caveat for Steam games on GE-Proton Wine:** GE-Proton's Wine bundles the
`lsteamclient` shim as a builtin and its default prefix routes Steamworks through it.
`lsteamclient` requires a **running Steam client**, so a headless dedicated server crashes
at Steamworks init (`Assertion failed ... src-lsteamclient/steamclient_main.c`). Neutralize
it so the game uses its own bundled `steamclient64.dll` instead:

- `export WINEDLLOVERRIDES="lsteamclient=d"`
- after `wineboot --init`: `find "$WINEPREFIX" -iname lsteamclient.dll -delete`
- and `wine64 reg delete "HKCU\\Software\\Valve\\Steam\\ActiveProcess" /f`

Also set `export PATH="/opt/${GE_PROTON_VERSION}/files/bin:${PATH}"` and
`export LD_LIBRARY_PATH="/opt/${GE_PROTON_VERSION}/files/lib64:/opt/${GE_PROTON_VERSION}/files/lib:${LD_LIBRARY_PATH}"`
so the GE-Proton Wine finds its own runtime libraries.

**Trade-offs (why GE-Proton Wine is opt-in, not the default):**

- Every Steam game needs the lsteamclient neutralization above or it crashes — it is not a drop-in swap.
- Per-start `wineboot --init` + cleanup adds startup latency; switching Wine builds forces a prefix rebuild.
- `winetricks` is fiddly against a Proton-flavored prefix (e.g. `starrupture` installs `vcrun2022`).
- No benefit for a game that already runs fine — only regression risk.

**Do not use the `proton run` wrapper for headless servers.** It forces the Steam Linux
Runtime + lsteamclient path, which needs a running Steam client and `bwrap`/user namespaces
that Docker's default seccomp profile blocks. `umu-launcher` was evaluated and does not solve
the Steamworks-headless problem either.

### Metrics (svc-metrics)

The `svc-metrics` s6 service (source: `svc-metrics/`) polls each game for its **active player
count** (consumed by the idle auto-shutoff feature) and a **server-ready** signal. It starts at
boot and reports the phase: `updating` until `bip-ops.sh` launches the game
(`/run/bipops-game-started`), `starting` until the probe answers, then `ready`. Games with no
probe, or whose probe never answers, are reported `ready` after a delay with `server_ready:
false`, which exempts them from idle shutoff. It reads the
`metrics:` block from the running game's `.bip-ops.yaml` at
`/gameservers/$BIPOPS_GAMESERVER/.bip-ops.yaml`. With no block, `strategy: none`, or an empty
strategy, only the phase is reported — so add a block to every new game that can report players.

Common keys:

- **strategy**: `rcon`, `a2s`, `logregex`, `http`, or `none`.
- **interval**: Poll interval as a Go duration (e.g. `30s`). Defaults to `30s`.
- **ready.log_pattern**: Regex matched against the gameserver log that marks boot complete.
- **ready.timeout**: Go duration (e.g. `25m`) after launch at which a game whose probe or ready line
  has not been seen is reported `ready` anyway (still without `server_ready`). Default 10 minutes; set
  it for a game whose normal boot takes longer (Dead Matter: 10-15 minutes), or the UI shows the
  server ready before it takes players.

Pick exactly one strategy sub-block:

| Strategy | Sub-block | Keys | Use when |
|----------|-----------|------|----------|
| `rcon` | `rcon:` | `command` (lists players), `players_regex` (match count = player count; match data rows, not headers) or `count_regex` (first capture group is the count, e.g. `(\d+) players online`), `port_env` + `port` fallback (default `25575`), `password_env` + `password` fallback, `password_prefix` (prepended at login, e.g. `admin:` for Frozen Flame), `password_file` (read at every login, wins over `password_env`; for a secret `start.sh` makes per launch, e.g. `gameservers/squad`) | The game exposes RCON |
| `a2s` | `a2s:` | `query_port_env` + `port` fallback (default `27015`), `host` (default: 127.0.0.1, then the container's own IPv4, since srcds games ignore A2S sent from 127.0.0.1; `loopback` or `container` pins one: Left 4 Dead ignores A2S from 127.0.0.1), `exclude_bots` (report players minus the reply's bot count; Condition Zero, CS2, CS:S and Fistful of Frags list their bots as players, TF2 its SourceTV) | Steam/Source game with an A2S query port |
| `logregex` | `logregex:` | `join_pattern`, `leave_pattern`, `log_file` (default `/var/log/gameserver/current`), `report_names` (default `false`), `count_pattern` (first capture group of the latest matching line is the count; overrides join/leave, e.g. `gameservers/cryofall`) | No RCON/A2S — tail the log for join/leave events or a periodic online count |
| `http` | `http:` | `players_field` (required, numeric top-level JSON field), `port_env`, `port` (default `8080`), `path` (default `/`) | The game serves a local JSON status endpoint. A 200 with the field also marks the server ready |

`report_names: true` shows the join/leave capture group as the player name in the BipOps player list. Leave it
unset (count only) unless the capture is a display name; many games only log a Steam ID or other internal
id, which must not surface in the UI. Verify with a real join line.

`port_env`/`password_env`/`query_port_env` name the **env var** holding the value, not the value
itself; each has a fallback default when the var is empty or unset. Set the fallback to the same default
`start.sh` uses: the platform sets the port env vars, but a local `docker run` does not, and a
wrong fallback leaves the server `starting` for 10 minutes and reports no players (Squad 44). Reference examples:
`gameservers/palworld` (rcon), `gameservers/tf2` (a2s), `gameservers/minecraft` (logregex),
`gameservers/risingworld` (http).

### Checklist

- [ ] Create `gameservers/<name>/.bip-ops.yaml` (include a `metrics:` block or `strategy: none`)
- [ ] Create `gameservers/<name>/start.sh` (make executable)
- [ ] Create `gameservers/<name>/config/<templates>` (if the game has configurable settings)
- [ ] Create `gameservers/<name>/README.md`
- [ ] Update `README.md` supported games list with link to new game's README
- [ ] Test by building the Docker image and running:
  `docker run --device-write-bps /dev/mapper/data_vg-data_lv:15mb -e BIPOPS_GAMESERVER=<name> ...`
- [ ] Pass the readiness gate: `make verify GAMESERVER=<name>` (proves the port binds, nothing more)
  with `VERIFY_ARGS="--port <game port>"`. Without `--port` the gate passes on svc-metrics' port
  9091 before the game starts, so it proves nothing.
- [ ] Test the stop (every game that keeps a world; see **Testing a stop** below) and say in the
  bipops-ui readme what a stop can lose.

### Limit disk writes in tests

The test host's data disk also holds the tracker's database. Uncapped installs saturate it, and the
tracker then times out and loses its sign-ins.

- Every test `docker run` must include `--device-write-bps /dev/mapper/data_vg-data_lv:15mb`,
  including containers you recreate or name yourself. `make verify` adds it on its own.
- Run one game server test at a time. The cap is per container, so parallel tests add up.
- Reuse the test's named `/game` volume instead of downloading the game again.
- Allow for slow installs: 18 GB of writes takes about 20 minutes at this rate.

### Testing a stop

The platform stops a server with Nomad (`kill_timeout = "30s"`). Since JUST-395 a stop runs in
this order (`bip-ops.sh`, all lines prefixed `[stop]` with a timestamp):

1. Docker sends TERM to `/init`; s6 forwards it to `bip-ops` (`S6_CMD_RECEIVE_SIGNALS=1`)
   instead of taking its services down first. X and svc-metrics stay up during the save.
2. `bip-ops` takes ofelia down (no scheduled backup during the save; a running one is cut) and
   runs `bip-stop-game <grace>`: TERM + CONT to every process of `bipops` except the supervised
   services and backups, then waits until they have all exited, and KILLs the rest after the
   grace. The grace is the game's `S6_KILL_GRACETIME` (default 10000 ms): `bip-init`, the
   entrypoint, moves it to `BIPOPS_STOP_GRACETIME` and gives s6 a 1000 ms grace, because s6's
   grace is a fixed sleep and every game process is gone by the time s6 shuts down. A game that
   exits after 2 s now stops after 2 s, whatever its grace.
3. The stop backup (`bip-backup`) runs after the game has exited, with what is left of
   `BIPOPS_STOP_TIMEOUT` (30 s) minus `BIPOPS_STOP_RESERVE` (4 s). If time runs out the
   backup is cut, never the save, and a cut backup leaves every snapshot as it was (see Backup
   System).
4. `bip-ops` exits; s6 takes the services down and exits.

A grace above ~20 s (Empyrion 25000) leaves little or no time for the stop backup when the game
uses all of it; the next scheduled backup after a restart covers it. Bound the stop hook to fit the
grace; time a stop on a grown world. With Wine, `wineserver -k` can block ~15 s
waiting for Wine's helper services (`services.exe`, `winedevice.exe`) after the game has exited;
once the game process is gone, SIGKILL the rest (see `gameservers/pixark/start.sh` `cleanup`).
Test exactly that, on the image the catalog pins:

1. Boot with the HCL's system env (`S6_KILL_GRACETIME` included) on a named volume, wait until the
   world exists, and list the save dir with mtimes (`find <dir> -type f -printf '%T@ %s %p\n'`).
2. `docker stop -t 30 <c>`, note the time, list the save dir again from a throwaway container on the
   same volume, and read the game's own log for its save/shutdown lines. A file written after the
   stop time is the save. `docker logs -t` timestamps every line: `[stop] ... stop requested`, the
   game's save lines, `[stop] ... game exited`, then "backup of <game> started at". Compare the save
   file with the same file in `/backups/snapshots/latest.0/<backupdir>` (md5): they must match.
3. Do it at least twice: with Wine, which process dies first decides the outcome (Empyrion saved on
   one stop and lost the save on the other before JUST-391). The stop must also finish inside 30 s.
4. Find the game's own save path before writing a stop hook: `docker exec -u bipops <c> kill -INT
   <game pid>` is a console Ctrl+C under Wine (Enshrouded logs `exit: Ctrl_C` and saves; Abiotic
   Factor, Sons of the Forest, The Forest, ASKA, No One Survived, SCUM and Subsistence exit without a
   save). Then use console `exit`/`save` (winecon, FIFO, telnet, RCON) or Ctrl+C, always with the
   noterm wineserver (see the wineserver lesson below).
5. A world that changes only with a player (No One Survived, Icarus without a prospect, The Forest)
   cannot prove a save; say so instead of guessing.
6. Pass the env the platform passes: every HCL `system_env_var`, each `env_var` default, and
   for each `port` block with `env = "X"`, `X=<internal>`. Without the port vars an a2s or rcon
   game never reports `server_ready`. With them, srcds games (HL2DM, CS2...) report it too:
   srcds binds 0.0.0.0 but ignores A2S sent from 127.0.0.1, so svc-metrics falls back to the
   container IP (JUST-398; before it they never reported ready, so an idle server never stopped).

### Lessons From Shipped Games

Each of these cost a full download-and-boot cycle to find. Check them before the first build.

- **Config keys from memory are wrong for new game versions.** Some servers abort on any unknown
  key (7 Days to Die V3 crashes on "Unknown config option" with a misleading Mono stack). Diff
  every key in your template against the stock default file the game ships. Get it with
  `/usr/lib/steamcmd/steamcmd.sh +app_update <appid> validate` inside the container; steamcmd is
  not on PATH. Grepping the game binary for key names is not reliable.
- **Unity `-logfile /dev/stdout` fails as the non-root `bipops` user.** Log to a file and
  `tail -n +1 -F` it to stdout so s6-log and svc-metrics still see the lines.
- **`logregex` join, leave and ready patterns must come from a real log**, not from memory. A
  wrong pattern silently reports 0 players, and idle auto-shutoff can then stop a populated
  server. If you have no live log, say so in the issue and ask for one.
- **Binary names and paths are guessed wrong** (Core Keeper is `CoreKeeperServer`, no
  `.x86_64`). Inspect the installed files in a container before writing `start.sh`.
  Also look for a vendor `README.md` or `*.sample` settings files in the install: EXFIL ships
  both (status API, RCON keys, every settings file), which beats community guesses.
- **Some servers log the join password in clear** (EXFIL: `Misultin.Host.ServerPassword = "..."`).
  Grep the first boot log with a test password set, and mask it in the tail (`mask-secrets` plus
  a pattern `sed` for values under 3 characters, see `gameservers/exfil/start.sh`).
- **Steam-discovered games need the query port mirrored.** If a game registers with the Steam
  server list (Icarus, most a2s games), the bipops-ui port for its query port needs
  `mirror_external = true`, or Steam advertises an unreachable port. Confirm with the
  `steam-query` skill against the live server. Benign noise like Icarus's
  `Login() failed: Empty Id` is not the bug.
- **"Anonymous" in an issue is not proof.** Some servers ship only inside the owned game app
  (Terraria 105600). If the vendor publishes a free server download, use `steamid: 0` plus an
  `install.sh` (see `gameservers/terraria`, `gameservers/minecraft`).
  A "Dedicated Server" app can also be an empty stub: Stormworks 1247090 installs anonymously
  but its `server64.exe` is 13 KB and only prints "The Stormworks dedicated server has been
  moved!" (the server now ships in the paid base game 573090, which installs 0 bytes
  anonymously). Check the installed size and `strings` the binary before writing `start.sh`.
- **Console-driven servers need stdin and a save on stop.** s6 and `bip-stop-game` SIGTERM every
  process, so a server that only saves on a console `exit` loses progress. Pattern in
  `gameservers/terraria/start.sh`: feed stdin from a FIFO, start the server in a subshell with
  `trap '' TERM INT` (ignored signals survive `exec`), and have `start.sh` trap TERM and write
  `exit` to the FIFO. Prove it by checking the save file mtime after `docker stop`.
- **Unreal servers replace an inherited SIGTERM "ignore"** (Frozen Flame exits without saving even
  under `trap '' TERM`). Start them with TERM/INT *blocked* instead (perl `sigprocmask`, which
  survives exec), then save over RCON from the `start.sh` trap: `svc-metrics rcon <command>` sends
  one command using the game's `metrics.rcon` block. See `gameservers/frozenflame/start.sh`.
  Once saved, end the server with SIGHUP (not blocked; Unreal treats it as a graceful exit,
  ~2 s for HumanitZ) instead of a console shutdown that saves again (see `gameservers/humanitz`).
- **Test the exact console command for a save, and check the reply, not the docs.** HumanitZ's README
  and wikis list `SaveGame`, which is only the in-game chat command: over RCON it does nothing and
  gets no reply (unknown commands are silent). The RCON command is `save`; it replies `Game saved!`
  after the files are written. HumanitZ also does not open RCON with an empty password, so
  `start.sh` makes a random one per launch (like Squad). Find a command by watching the save file
  mtime, one command at a time, away from the game's autosave and boot-time saves.
- **Servers that pad the login with extra packets.** HumanitZ answers the RCON login with two
  `None` packets (RESPONSE_VALUE, then AUTH_RESPONSE, both id 1) and replies with id 0 or 1
  whatever id the command used. Before JUST-399 svc-metrics took the second `None` as the reply,
  so HumanitZ always read 0 players and never `server_ready`. svc-metrics now skips any
  AUTH_RESPONSE or empty packet with the auth id. Check a new RCON game's raw packets.
- **Never `set -x` before a launch that carries a secret** (password, RCON password, Steam GSLT):
  the trace goes to the server log and Loki. Launch through
  `/gameservers/_shared/run-masked.sh VAR... -- <cmd> <args>` instead. It prints the launch line and
  all server output with the value of each named env var replaced by `***`, so it also covers a server
  that echoes its own command line (UE). It execs, so `run-masked.sh ... &` gives the server PID. For a
  log that is tailed from a file, put `/gameservers/_shared/mask-secrets VAR...` in the tail pipeline
  before `grep` (see `gameservers/stationeers`). Values under 3 characters and unexported script
  defaults are not masked.
- **Mask passwords the server echoes by pattern** when the value is not in an env var (Frozen Flame
  logs its generated RCON password; cs16 masks rcon packets): pipe output through a `sed` that ignores
  TERM (see `gameservers/frozenflame`, `gameservers/_hlds/mask-passwords.sed`).
- **Some servers cannot save on stop at all.** Stationeers on Linux has no console (Windows-only
  console init), no RCON and ignores SIGTERM for saving; autosave also skips a paused (empty)
  world. Decompile `Assembly-CSharp.dll` with `nix-shell -p ilspycmd` to check save, quit and
  pause paths before designing a stop hook, and document the loss window in the game README.
- **A Steam query port is not proof of A2S.** Rising World passes a query port to Steam's
  GameServer.Init and binds it, yet never answers A2S_INFO. Probe it before choosing `a2s`;
  its HTTP query webserver (`strategy: http`) was the working source.
- **Servers that bind without SO_REUSEADDR cannot restart in the same container while query
  connections sit in TIME_WAIT** (Rising World's webserver: `Address already in use`, exit 1).
  svc-metrics polls every 30s, so a restore relaunch would hit it. Wait in `start.sh` for the
  port to clear (see `gameservers/risingworld/start.sh`).
- **`pkill -f`/`pgrep -f` inside `docker exec bash -c '...'` matches the bash -c itself** and
  kills your own shell (exit 143). Use `pgrep <exact process name>` or anchor with `^`.
- **A save on stop has `S6_KILL_GRACETIME` ms** (default 10000 since JUST-395, 3000 before). The
  game gets TERM and is KILLed when the grace runs out; it is no longer a fixed wait (see Testing a
  stop). Nomad's own default `kill_timeout` is 5s (the platform sets 30s). CryoFall saves on SIGTERM
  but needs about 5s to compress the save, so its bipops-ui HCL sets `S6_KILL_GRACETIME=15000`. Time a stop
  with `docker stop -t 30` and compare the save mtime; a test without s6 (bare `docker run bash`)
  hides this.
- **.NET servers** (CryoFall): install the runtime into `/game/.dotnet` from `start.sh` with a pinned
  version and sha512 rather than growing the image. The .NET host handles SIGTERM itself
  (an inherited ignore does not survive), so check the game's own shutdown path first.
- **Some servers rewrite their own settings file** (Dragonwilds writes `ServerGuid` and the admin list
  into `DedicatedServer.ini`). A gomplate `configs:` entry would wipe those on every start; merge the
  managed keys in place from `start.sh` instead (`gameservers/dragonwilds/start.sh`).
- **rsnapshot snapshots hold the full source path** (`latest.0/game/<...>/<backupdir>`), because of
  `--relative`. `bip-restore` restores from that subtree. Before 0.33.0 it copied the snapshot root
  into `backupdir` with `--delete`, nesting it and deleting the live saves.
- **A fast restore used to stop the container.** When a restore finishes before `bip-ops.sh` sees the
  game exit, the maintenance flag is already gone. `bip-restore` now also leaves
  `/run/bipops-relaunch`, which `bip-ops.sh` consumes. Test a restore with `docker exec <c> bip-restore
  latest.0` and check the game relaunches.
- **Stopping the game used to run a backup.** `bip-stop-game` TERMed ofelia, and its `finish` ran
  `rsnapshot latest`, which rotated `latest.0` and wrote the state being replaced as the new `latest.0`. A
  restore of `latest.0` then put that state back and reported success (0.33.0, found on Dragonwilds).
  `bip-restore` stages the snapshot before the stop. Since JUST-395 ofelia has no `finish` and
  `bip-stop-game` leaves ofelia, X, svc-metrics and running backups alone (it also no longer waits 60 s
  for a restarted ofelia). Test a restore by corrupting the live save first, then compare checksums
  with the snapshot taken before.
- **A restore used to wait 60 s for processes that ignore TERM** (JUST-114). `bip-restore` called
  `bip-stop-game` with no grace, so it used its 60 s default, while a container stop passes
  `BIPOPS_STOP_GRACETIME` (the game's `S6_KILL_GRACETIME`). Wine games keep two processes that ignore TERM
  on purpose (the game with TERM blocked, the `noterm` wineserver); only `start.sh`'s cleanup ends them,
  so if they outlive it (or any stray `bipops` process does) a restore stalled for the full minute.
  `bip-restore` now passes `BIPOPS_STOP_GRACETIME`. It reaches the restore through svc-metrics (the API);
  a plain `docker exec <c> bip-restore` lacks the s6 container env and still waits 60 s.
- **The stop backup used to run before the game saved** (before JUST-395): s6 took its services down
  first, so ofelia's `finish` backed up the pre-save state and only then did the game get TERM. The
  stop backup never held the final save, and on a large world it could use up the 30 s before the
  game saved. Reproduced on Terraria, CryoFall and PixARK. Do not move backup work back into an s6
  `finish` or `down` script.
- **The image's `awk` is mawk, which block-buffers its input on a pipe.** A log filter like
  `> >(exec awk '...')` then shows nothing until 4 KB of output piles up, and readiness never
  fires. Use `awk -W interactive` (and `fflush()` after `print`). See `gameservers/archean/start.sh`.
- **Some UE servers block-buffer stdout when it is not a terminal** (Astro Colony): the console
  output stops mid-boot for minutes, so the ready line and Loki lag. Send stdout to `/dev/null`
  and `tail -n +1 -F --pid` the `-log` file in `Saved/Logs/` (see `gameservers/astrocolony/start.sh`).
- **Steam net driver servers may bind no socket on the game port** (Astro Colony): game traffic
  rides Steam P2P over the query-port socket, so `-Port` is safe to change, but A2S still
  advertises it; mirror both ports. Use the query port for `make verify --port`.
- **Programs that block-buffer stdout on a pipe need a pty.** Soldat's FreePascal runtime flushes
  only full 256-byte buffers when stdout is not a terminal, so its ready line reached the log 45 s
  late (and partial lines got glued to others). Run such a server through
  `/gameservers/_shared/pty-run.py <cols> <cmd>` and strip the pty's `\r` in the output filter.
  `stdbuf` does not help with programs that do not use libc stdio. Check with `docker logs -t`:
  the ready line should come within a second or two of the line before it.
- **Files the server writes inside the install are reset by a Steam validate** (Soldat's
  `banned.txt`, `remote.txt`). Keep the real copy in the backup dir, copy it in before the launch
  and back while the server runs (`gameservers/soldat/start.sh` `sync_back`).
- **A game's own lobby API can prove settings without a client.** Soldat's public list
  (`https://api.soldat.pl/v0/servers`) shows name, password (`Private`), mode, map, slots, bots and
  realistic/survival flags of a test server a minute after it registers. A test server with
  listing on is public for a few minutes: give it a test name.
- **No leave line in the log? Poll the console.** Archean logs joins only. Its `start.sh` writes
  `list` plus an unknown command to the console FIFO every 30s; the unknown-command error marks
  the end of the reply, and an awk filter turns the reply into one `count_pattern` line.
- **Look for a periodic heartbeat with a player count before giving up on metrics.** Beasts of
  Bermuda has no A2S (EOS listing), an undocumented RCON and no join lines, but logs
  `Memory heartbeat: ... Players=N` every 5 minutes; a `count_pattern` on it works. Wait 5+ minutes
  of a live log before deciding.
- **One SteamCMD depot can ship both Linux and Windows builds** (Beasts of Bermuda: `LinuxServer/`
  and `WindowsServer/`, 3.6 GB each). Size the disk for both.
- **SCS truck servers (ATS, ETS2) need exported map files and ignore `-homedir` on Linux.** The home
  is `$XDG_DATA_HOME/<Game Name>` (spaces), so `gameservers/americantrucksimulator/scs-server.sh`
  symlinks it to a space-free data dir. stdout is block-buffered: follow `server.log.txt` instead.
  A rejected `server_logon_token` makes the server exit ("Steam log on failed - code 8"); the
  launcher retries without it. ETS2 (`gameservers/eurotrucksimulator2`) reuses `scs-server.sh` with its
  own arguments; the Pelican egg repo's December 2022 map exports still load on 1.62s for both.
- **Unity servers die on SIGTERM, and a *pending* blocked TERM can crash their exit** (Turbo Sliders
  Unlimited). An inherited ignore does not survive; blocking does, and `/quit` (via the game's
  `autorun.src` file) still aborts the session and saves, but the process then segfaults in teardown.
  Check that the save happens before the crash, and set `ulimit -c 0` in `start.sh`: the host's
  `core_pattern` pipes cores to systemd-coredump, so every stop would dump one on the Nomad host.
- **Read the server's EULA before building: some forbid paid hosting.** Just Cause 3 Multiplayer (app 619960,
  JUST-115) installs anonymously and runs, but its `EULA.txt` (nanos GbR) grants only "personal, non-commercial"
  use (2.1) and forbids any commercial benefit (3.1) or requiring payment to access or use it (3.2); only
  non-profit donations are allowed (3.4). It was not added; the owner decides. `grep -n -i "commercial\|pay money"`
  the install's EULA/licence files during the gate checks. Technical facts measured on 2026-12-30 (build
  24903375, version 1.0.4.0, network version 19, 341 MB, native 64-bit, updated 2026-08): the root
  `steamclient.so` is 32-bit, so link `linux64/steamclient.so` into `~/.steam/sdk64` or Steam (and the game
  socket) fails; it writes a default `config.json` on first start and, with no `packages/`, loads the bundled
  official `freeroam`/`chat`/`spawn-menu` packages; it binds UDP 4200 (game, Steam sockets), UDP 4201 (A2S,
  answers only with `announce: true`) and TCP 4203 (`jcmp http`, 404 on `/`); `steamPort` 4202 binds nothing.
  With `announce: true` it lists on Steam's master server (client gameid 619910, name and password flag read
  back); `platform-services.just-cause.mp` (banner upload) returned Cloudflare 522. ~110 MB RSS idle; the
  password is not logged; TERM exits at once.
- **The Isle EVRIMA (app 412680, branch `evrima`) is blocked on an EOS client pair (JUST-100).** The install is
  the full Linux server (1.5 GB, UE5, `TheIsleServer.sh`), but with no `[EpicOnlineServices]`
  `DedicatedServerClientId`/`DedicatedServerClientSecret` it exits at boot (`ClientCredentials.ClientId must be
  an ANSI string between 1 and 64 in length`, `RequestExit(1)`). The install ships no value (only the key name
  in the binary). Community eggs/templates all hard-code one shared pair; no developer source for it was found
  (2026-12-27), so the game was not added. Game.ini key names are in the binary's strings (`bQueueEnabled`,
  `QueuePort`, `bRconEnabled`, `MaxPlayerCount`, `ServerDayLengthMinutes`, `AdminsSteamIDs`, ...).
- **Steamworks `InitGameServer returned false` on a native server** usually means steamclient.so is
  not in `~/.steam/sdk64`; symlink the copy the game or SteamCMD ships (`gameservers/turbosliders`).
- **rsnapshot has no per-game excludes.** To keep logs out of a `backupdir`, move the log folder
  elsewhere and leave a symlink (rsync copies the link). See `gameservers/turbosliders/start.sh`.
- **Games with their own server list have no A2S** (Puck registers with its own backend). Decompile the
  game DLL (`ilspycmd -p`) for a join/leave log line with a count; Puck logs
  `Client connected (id) N/max` after Netcode updates its list. Print a `0/max` baseline line from
  `start.sh` at each launch (matched by the same `count_pattern`) so a relaunch never keeps a stale count.
- **.NET servers that load JSON config can die at boot on the host's inotify limit** (Everlast:
  `The configured user limit (128) on the number of inotify instances has been reached`). The limit
  is per uid across every container on the host. Set `DOTNET_USE_POLLING_FILE_WATCHER=1` in `start.sh`.
- **A shutdown countdown can be longer than any stop grace.** Everlast waits 2 minutes on SIGTERM when
  players are online; a second SIGTERM cancels it. Grep the binary's UTF-16 strings
  (`strings -el`) for shutdown/countdown messages; .NET AOT and Mono keep their log text there.
- **A game's own control/admin CLI can beat A2S for player counts.** Everlast's query port answers A2S
  only while the server is listed; `Raptor.Game --admin status` reads a local control socket. Poll it
  from `start.sh` and print a `count_pattern` line on change (`gameservers/everlast/start.sh`).
- **`configure-game` used to create `backupdir` as root with `mkdir -p`** and chown only the leaf, so
  parent dirs a fresh install had not made yet stayed root-owned (Abiotic Factor: `mkdir .../Saved/Logs:
  Permission denied`; 7 Days to Die: first boot exited with "Permission denied" on
  `/game/sdtd-data/server.log`, up to 0.35.0). Since 0.36.0 it chowns every dir it creates under
  `/game` (`make_owned_dir`). Test a new game on a fresh volume anyway.
- **Some UE servers ship an `Engine.ini` that turns logging off** (No One Survived: `[Core.Log]
  global = none`), which hides the ready line and errors. Strip the section in `start.sh` and filter
  the noise instead. UE also rewrites `Game.ini` at boot keeping only values that differ from its
  defaults (`;METADATA=(Diff=true...)`), so a managed key vanishing from the file is normal: merge
  the keys again on every start.
- **Not every Wine server needs X.** Abiotic Factor (UE5) runs under distro Wine with `usex: false`
  and `unset DISPLAY`. Try headless first; it saves the Xvfb process. Unity servers can still need
  it in batch mode: V Rising exits 1 right after `Failed to create batch mode window` (Wine:
  `nodrv_CreateWindow ... no driver could be loaded`) without a display.
- **Servers that print their settings at boot leak passwords** (V Rising dumps its host settings JSON,
  `"Password"` and RCON password included). Mask them in the log filter, not only on the command line.
- **A Steam query port that is not listed may not answer A2S** (V Rising with `ListOnSteam: false`
  binds the query port but never replies). For `strategy: a2s`, keep the listing on or the server
  stays `starting`.
- **Wine turns SIGINT into a console Ctrl+C**, which many Windows servers handle as "save and quit"
  (V Rising: `SaveOnExit()`). To use it on stop (`gameservers/vrising/start.sh`): `wine X.exe` runs
  the game as a separate process under `start.exe`, so send INT to the game's own pid
  (`pgrep -f '^Z:.game.X\.exe'`); start it with TERM blocked *and HUP ignored*, because the
  container stop also sends SIGHUP and Wine unblocks HUP in some threads (an inherited ignore holds,
  Wine installs no HUP handler); keep `set -e` out of the stop trap (s6 TERMs the trap's own
  `sleep`); give the game a private TERM-blocked Xvfb, since s6 stopped `svc-x11` before the save
  (before JUST-395; X now stays up until the game exits, and no HUP is sent);
  and finish with `wineserver -k` plus killing Wine's autolaunched dbus, which inherit the block.
- **`S6_KILL_GRACETIME` was a fixed wait** before JUST-395 (a V Rising stop took 15+ seconds with a
  15000 grace though the game was gone after 5). Now `bip-ops` returns as soon as the game exits, but
  a grace above ~20 s still eats the stop backup's time when the game uses it all.
- **Match-based hosts exit when the match ends** (Warzone 2100 `--autohost` exits 0 after game over).
  Loop in `start.sh`: relaunch on exit 0, exit on any other code, and stop over the command interface
  (`shutdown now`) so a stop is not mistaken for a match end. See `gameservers/warzone2100/start.sh`.
  To test a finished match without a human, join from a second copy of the game inside the container
  (`warzone2100 --autogame --headless --join=127.0.0.1:2100`): it readies up so the match starts.
  That `--autogame` player is then kicked at match start ("Your data doesn't match the host's!",
  index 26 = DATA_SCRIPT: it loads an AI script for its own seat), so the match continues AI-only.
  Clients that stay in the match: `--autogame --headless --spectate=127.0.0.1:2100` (own `--configdir`
  each; they ready up and keep receiving the game stream). Only the last joining `--autogame` player
  stays ready, since every join resets ready states. The image has no `ss`: measure traffic from
  `lo` in `/proc/net/dev` (JUST-373: ~37 kbps total for 2 spectators, 10 slots, 9 Hard AI).
  The public lobby refuses game names containing "Warzone" (INPUT_VALIDATION_FAILED, and it bans
  hosts that repeat a refused name) and the game asks for a listing only once per room. Never
  test a refused name against the real lobby: the sandbox and live servers share one public IP.
  Test the filter with a stub binary that prints the `WZEVENT: lobbyerror` line instead. A
  listing from the sandbox always ends in HOST_NOT_ACCESSIBLE (no port forward), which still
  proves the name passed the lobby's name check. The success event is `WZEVENT: lobbyid: <id>`.
- **UE4 servers can write their log file only at exit** (ARK: Survival Evolved: `ShooterGame.log` stayed
  empty for the whole run and stdout has almost nothing). Pass `-FORCELOGFLUSH` and follow the file.
  ARK also logs its full command line (`Commandline: ...`), so keep passwords in `GameUserSettings.ini`.
- **A teardown crash after the save is still a clean stop.** ARK saves on SIGTERM, then dies with
  SIGSEGV or SIGABRT. Treat a signal exit after a stop request as success in `start.sh`, and set
  `ulimit -c 0`. Map memory differs a lot (ARK: 5 GB for The Island, 12.5 GB for Genesis Part 2);
  `gameservers/arksurvivalevolved/start.sh` reads the cgroup memory limit and falls back to the default map.
- **An issue saying "32-bit" can be wrong.** Check the ELF class: `od -An -tx1 -N5 <binary>` ends in
  `01` for 32-bit and `02` for 64-bit (ARK 376030 is 64-bit).
- **`update-game` ignores an `install.sh` exit status** (its output pipes into s6-log without
  pipefail), so a `steamid: 0` game whose install fails still launches. Repeat the completeness
  check in `start.sh` and exit with an error (`gameservers/_hlds/hlds-start.sh`).
- **HLDS (GoldSrc, app 90) games share `gameservers/_hlds`** (`hlds-install.sh <mod>`,
  `hlds-start.sh <mod> <port> <map> <maxplayers>`); see `gameservers/cs16`. The engine also searches
  `<mod>_downloads`, so settings (`+servercfgfile bipops.cfg`) and custom maps live there as one
  backupdir. `<mod>_addon` is not searched by the server. The `steamclient.so` in `/game` fails
  (`Unable to initialize Steam`): link SteamCMD's `linux32/steamclient.so` into `~/.steam/sdk32`. The engine
  prints every remote console packet with its password, even bad ones: mask with `mask-passwords.sed`.
  It also echoes a queried password cvar (`"sv_password" is "..."`), masked since 0.45.0. With `log on`, every map start also logs
  `Server cvar "sv_password" = "..."` (seen on TFC, masked since 0.46.0). Team Fortress Classic (`gameservers/tfc`)
  has its own password cvar `tfc_adminpwd`: always set blank and masked too. TFC friendly fire is the `mp_teamplay`
  bit field, not `mp_friendlyfire`. Half-Life itself
  (`gameservers/halflife`, mod `valve`) uses the same scripts unchanged, and `valve_downloads` is searched too.
  An empty server does reach the time limit, but holds intermission 120 s (no one to press a key) before the
  next map: wait that long when testing a map rotation without players. Day of Defeat (`gameservers/dod`) changes
  map right at the time limit. Its stock maps each ship a `dod/<map>.cfg` that the game runs after `bipops.cfg`
  (class masks and `mp_spawnbazookas` only); its game-library cvar defaults are readable from `dod.so` (the
  `cvar_t` in `.data` points at the name and default strings), and TEXTREL code makes `objdump -dR` show which
  cvar a check reads. A2S_RULES on the game port lists the live `mp_` values without a remote console password.
  `sv_region` does not exist in engine build 10211 (no reply over the remote console).
  Half-Life: Opposing Force (`gameservers/opposingforce`, mod `gearbox`) picks Capture the Flag per map: the map world's
  `defaultctf 1` key (op4ctf_*, op4cp_park) installs the CTF rules, `mp_ctfplay` does nothing, and a mixed rotation
  works. The Steam browser game type ("Opposing Force"/"OpFor CTF") is set once at server start and goes stale after a
  map change of the other mode. `sv_alltalk` is not registered by opfor.so (no reply). Every HLDS game's first map change
  loads the FIRST map of the mapcycle, whatever the current map: a server started on that map plays it twice.
  `_hlds/hlds-start.sh` (`hlds_rotate_mapcycle`, since 0.49.1) rewrites the rendered mapcycle of every HLDS game to
  begin after the starting map (after the fallback when the map is unknown).
  Counter-Strike: Condition Zero (`gameservers/czero`) has `fallback_dir "cstrike"` in its liblist.gam: the install check
  and the start-map lookup cover the fallback folder too (`hlds_fallback_dir`, `hlds_map_exists`). Its official bots
  count as A2S players (bots field set), so its metrics block sets `a2s.exclude_bots`. `BotProfile.db` has only 21 expert
  profiles: more expert bots never join and print "All bot profiles at this difficulty level are in use." every frame.
  On a map without a `.nav` file the first bot builds one (no A2S replies meanwhile, ~1 min for de_inferno), then the game
  library quits the server with a segfault (exit 139); `czero/start.sh` relaunches on that map.
- **Sven Co-op (`gameservers/svencoop`) is its own app (276060), not HLDS app 90**: plain `steamid` install,
  `svends_i686` launched directly (`svends_run` relaunches after a crash). It reuses only `_hlds/mask-passwords.sed`
  and `hlds_rotate_mapcycle`. `svencoop_addon` is searched before `svencoop` (settings, custom content, backupdir).
  Every map start runs the server cfg, then `default_map_settings.cfg`, then the map's own `maps/<map>.cfg`, which
  resets the time limit and more: `start.sh` feeds the console from a FIFO and runs `bipops_rules.cfg` again after
  each `Started map` line (needs `log on`). `mp_survival_starton` is read only at map init, so a later cvar change
  does nothing (the cvar reads back right but survival ignores it): `start.sh` writes copies of
  `default_map_settings.cfg` and the map cfgs that set it into `svencoop_addon` instead. Survival never activates on
  an empty server; to check settings without a client, a test-only AngelScript plugin in
  `svencoop_addon/scripts/plugins` plus `svencoop_addon/default_plugins.txt` and `as_reloadplugins` can print
  `g_SurvivalMode.GetStartOn()` (remove it afterwards). `adminsfile` opens relative to `svencoop` without the search
  path (`../svencoop_addon/admins.txt` works). The engine caps `+maxplayers` at 32. `mp_logfile 0` (not `sv_logfile`)
  stops game log files, which would hold remote console lines with the password.
  The engine ends a command-line `+map` value at the next word starting with `-` or `+`, so `+map -sp_campaign_portal`
  boots with no map (only the `map <levelname>` usage line): `start.sh` loads such a name with a console `map` queued
  in the FIFO. The mapcycle handles the dash name, but after manual `changelevel` jumps the game picked other next maps
  (history-based, unexplained): test rotation from a fresh start and read `mp_nextmap_cycle` on the console.
- **Chivalry: Medieval Warfare (`gameservers/chivalry`, app 220070, 32-bit UE3/UDK)**: the server needs
  `steam_appid.txt` (219640) next to its binary or it never logs on to Steam nor binds the query port (game port
  only, never listed), plus SteamCMD's `linux32/steamclient.so` on `LD_LIBRARY_PATH`. Without `-nohomedir` its
  `-configsubdir` folder goes to `~/.local/share/TornBanner/Chivalry` (lost on restart). Let the server generate
  that folder itself (`start.sh` does a short first launch): a hand-seeded folder makes it abort within 2 s, and
  under s6 one abort also deleted its own binary while SteamCMD still reported "fully installed" (a later start
  saw `binary=missing`; only `app_update validate` restores it, since update-game skips a matching buildid).
  A config file you edit as root in a test container stays root-owned 600 and the server silently runs on
  built-in defaults: edit with `docker exec -u bipops`. It writes no log file on Linux (stdout is only Steam's
  boot lines), so readiness is a2s. Its remote console (TCP 27960, fixed) logs in with SHA-1(admin password +
  challenge) and accepts an EMPTY password, hence the random per-launch admin password. Test client and protocol:
  `gameservers/chivalry/README.md`. An empty server never changes map on its own (round timer waits for players):
  test map changes over the console (`CHANGE_MAP`/`ROTATE_MAP`).
- **Source games with an install risk share `gameservers/_srcds`** (`srcds-install.sh <appid> <gamedir> [required files]`;
  see `gameservers/left4dead`). It retries a plain Linux install, then runs the "Invalid platform" workaround
  (one anonymous session: force windows + `app_update`, force linux + `app_update validate`), and checks
  every attempt; `start.sh` sources `srcds-lib.sh` and repeats `srcds_install_problem`. On 2026-12-26 both
  Left 4 Dead (222840) and Left 4 Dead 2 (222860) installed plain; the workaround also gave a full L4D2.
- **Left 4 Dead servers default to lobby-only joins** (`sv_allow_lobby_connect_only 1`): direct `connect ip:port`
  is refused until the cfg sets 0. L4D has no `sv_setsteamaccount` (no GSLT), its mission files have CRLF line
  endings, and versus always runs on Normal difficulty. A2S still answers while the empty server hibernates, but not to
  queries from 127.0.0.1: its metrics block sets `a2s.host: container`.
  A non-VPK file named `*.vpk` in `left4dead/addons` makes the server exit 0 after "Console initialized."
  with no error; `start.sh` moves such files aside.
- **bipops-ui `bool` settings arrive as `true`/`false`.** Source and GoldSrc cfgs read `mp_friendlyfire true`
  as 0, so a plain `{{getenv}}` silently keeps a switch off. Map it in the template:
  `{{if eq (getenv "X" "0" | strings.ToLower) "true" "1"}}1{{else}}0{{end}}` (`gameservers/cs16`).
- **Distro `.deb` servers need their library deps in the image.** `install.sh` runs as `bipops` (no apt),
  so unpack with `dpkg-deb -x` and add missing shared libraries to the late `RUN apt-get` layer in the
  Dockerfile (check with `ldd <binary> | grep "not found"`). Keep it late so the Wine layers stay cached.
- **EOS-listed UE5 servers may not answer A2S at all** (Squad v10: Steam game server API initializes and
  binds the query port, yet no port replies). Squad's console `ShowServerInfo` returns JSON with
  `PlayerCount_I`; `gameservers/squad` polls it with `strategy: rcon`. svc-metrics does not inherit the
  `start.sh` environment, so a per-launch console secret goes through `rcon.password_file`.
- **Valve-spec RCON servers send an empty RESPONSE_VALUE before the auth reply** (Squad). Before 0.43.0
  svc-metrics read that queued auth reply as the command reply and got an empty body; `rconExec` now
  skips empty packets with the auth id.
- **Squad's join password is runtime-only.** `AdminSetServerPassword` works only after the online
  session exists and is cleared on every layer change, so `gameservers/squad/start.sh` re-applies it
  whenever `ShowServerInfo` says `"Password_b":false`.
- **Steam's A2S challenge** (Space Engineers): A2S_INFO first gets `S2C_CHALLENGE` (0x41 + 4 bytes)
  and only answers a repeat that carries the challenge. Before 0.44.0 svc-metrics did not resend, so
  such games never got a player count or `server_ready`. Fixed in `svc-metrics/a2s.go`.
- **.NET Framework servers may run on Wine's Mono** (Space Engineers 01.211, in-game and mod scripts
  included). Try it before installing `dotnet48`. Space Engineers still needs `winetricks vcrun2019`
  (it checks the VC++ registry key and exits); winetricks installers need a display, so
  `gameservers/spaceengineers/start.sh` runs a private Xvfb only for that one-time step.
- **Wine games whose world settings live in the save** (Space Engineers `Sandbox_config.sbc`): the
  server config applies only to new worlds. Patch the managed keys into the save at every start.
- **Wine servers**: Unreal servers often crash-loop under distro Wine. Spaces in a Wine
  `backupdir` path break rsnapshot. Servers that route through Steam Datagram Relay bind no
  gateable port. Expect Wine titles to need hand work; native Linux servers are much cheaper.
- **Quake Live (`gameservers/quakelive`)**: the console output is block-buffered on a pipe (nothing after
  "Setting breakpad minidump" until exit): run it under `stdbuf -oL -eL`. It reads console commands on stdin
  even without a tty, so `start.sh` feeds it from a private FIFO; that is how tests change maps (`map trinity ca`)
  and query cvars, and how a stop sends `quit`. A raw TERM kills it at once (exit 143) without writing its access
  list. `sv_idleExit` (default 120, seconds) exits the whole game, and so the container, that long after no map is
  loaded (`killserver` or a map that fails to load); it does not fire on an empty server, with or without bots.
  `server.cfg` sets it to 0. It writes `access.txt` with CRLF line ends: strip them before editing lines. `bot_minplayers` bots persist
  across map and mode changes and A2S reports them in the bots field. Workshop downloads work anonymously (the
  install dir's `steamapps` must be writable by the game user). No `~/.steam/sdk64` link is needed.
- **Avorion (`gameservers/avorion`)** must run from `/game` (it loads `data/scripts` and the local `steamclient.so` from
  the working directory; elsewhere Lua includes fail and Steam init falls back to TCP). Every port is its own flag
  (`--port`, `--query-port`, `--steam-query-port`, `--steam-master-port`); with Steam networking nothing binds the game
  port and the Steam query socket carries the game. A non-default query port only works for listed servers ("Join via
  IP" then fails), so it is always listed. Command-line settings are written into `server.ini`, and the server ignores a
  `server.ini` that starts with a blank line. A missing `Seed`/`Scenario` key makes seed `0` / a Creative galaxy.
  `--admin a,b` adds only `a` (repeat the flag). Console lines written back to back get merged, and one line of ~230+
  characters closes the console until restart (`input closed.`, serverlog only), so players come from A2S. `/run <lua>` on the console
  reads live settings (`Server().maxPlayers`, `GameSettings().permaDestruction`), `Galaxy():loadSector(x, y)` loads load.
- **Empyrion (`gameservers/empyrion`)** runs `EmpyrionDedicated.exe` directly under distro Wine (no launcher, no
  winetricks) but needs a display even with `-batchmode -nographics` (private TERM-blocked Xvfb, as V Rising). Its
  playfield server processes inherit the TERM block; the stop is `saveandexit 0` over the telnet console (port +4,
  random password in the `-dedicated` yaml, `/dev/tcp` from bash), about 2 s for an empty world. It needs the
  noterm wineserver (one of two stops lost the save without it), and after `Done cleaning up` in its log the Unity
  process lingers 20+ s before exiting, so the stop hook moves on at that line; HCL grace 15000 (stop ~17 s). `-dedicated <file>`
  and `-logFile` resolve relative to `/game` and `DedicatedServer/` respectively. A2S answers on game port + 1 only while
  `Srv_Public: true`, so players come from the per-minute `INFO: Uptime=... players= N` log line. The console's `diffs`
  shows the live difficulty values; A2S_RULES on the query port shows `MaxStructures`, `GameModeId`, `PasswordNeeded`
  and `ServerInfo`. Stock `gameoptions.yaml` files put column-0 comments inside dataset entries: a patcher must not
  treat them as the end of an entry. A save folder pre-created with a `gameoptions.yaml` keeps it (no
  "Copied gameoptions"), so world rules count from a new world's first start. Nothing loads a playfield without a client.
- **wineserver dies on SIGTERM and takes every Wine process with it.** It unblocks and catches TERM
  (`SigCgt` has bit 15 even when started under a TERM block), so a stop path that needs Wine after
  the container's TERM broadcast (typing a console command, `wine` helpers) fails with
  `wine client error:0: recvmsg: Connection reset by peer`. Start the wineserver yourself first with
  `LD_PRELOAD=/usr/lib/bipops/noterm.so wineserver -p` (`tools/noterm`: TERM, HUP, INT and QUIT
  handlers become SIG_IGN) and end it with `wineserver -k` after the save (`gameservers/returntomoria`).
  GE-Proton games use `/opt/${GE_PROTON_VERSION}/files/bin/wineserver` the same way (`gameservers/enshrouded`:
  Ctrl+C saves in about a second). V Rising and Space Engineers saved on 2 of 2 stops without it (JUST-391).
- **Windows servers that read their console with `ReadConsoleInput` cannot be fed from a FIFO or a
  pty under Wine** (Return to Moria: `Failed to read console: 'Invalid handle.'`; without any display
  it exits at once). Give the server a private Xvfb so Wine creates a real console (conhost), then
  attach to it with `/usr/lib/bipops/winecon.exe send|dump|tail <pid or exe name>` (`tools/winecon`,
  Go cross-built for windows, `AttachConsole` + `WriteConsoleInputW` / `ReadConsoleOutputCharacterW`).
  Its output goes to the console window only, not to stdout or the log file: `winecon tail` copies it.
- **Return to Moria (`gameservers/returntomoria`)**: anonymous install (4.4 GB, no product key), UE4
  under distro Wine. Its config, permissions and rules files sit next to `MoriaServer.exe` and are
  replaced (not edited) when the server rewrites them: `start.sh` keeps them in the backupdir with
  symlinks and re-adopts a replaced file every minute. Console `exit` saves in under a second; Ctrl+C
  exits after a minute without a save. Difficulty in the config counts only for new worlds; the console
  `setdifficulty`/`setcustomdifficulty` changes the loaded world and the save keeps it. Some categories
  clamp levels silently (EnemyAggression has no verylow; Survival/Mining/World drops no veryhigh). An
  empty server pauses (the UE frame counter nearly stops), so `ServerFPS`/`LoadedAreaLimit` cannot be
  checked without players. Players: console `players` ("Players: 0/8"); no join seen yet.
- **Wine's GStreamer backend can kill a UE server at map load** (PixARK: `*** bit out of range 0 - FD_SETSIZE
  on fd_set ***: terminated` plus a `libgstopenni2.so` segfault on stdout, then the server exits 0 a few
  minutes after `LogNet: Browse:` with nothing in its log). `WINEDLLOVERRIDES="winegstreamer=d"` fixed it; the
  server only loses its intro movies (`LogWmfMedia:Error`).
- **PixARK (`gameservers/pixark`)**: anonymous install (2.5 GB), ARK engine v1.253 under distro Wine, headless
  (`usex: false`). It binds UDP game port + 1 (not the game port itself, which A2S still advertises), UDP query,
  TCP cube port (voxel terrain stream) and TCP RCON. A query port of game port + 1 collides with the raw socket.
  `MaxPlayers` in GameUserSettings.ini is ignored (A2S showed 70): pass it in the map URL. `SessionName`,
  passwords, `ServerPVE` and `AutoSavePeriodMinutes` work from the INI; the server drops keys at their default.
  It logs the RCON password at start (`RCONServer Initianlized, Password : ...`): mask it. `-Seed=` only seeds a
  new world (World.ini `ServerSeed` wins). `Full Startup` comes 2+ minutes before a new (or reloaded) world is
  playable; ready is the Steam registration (`FOnlineAsyncTaskSteamCreateServer bWasSuccessful: 1`), after
  `server is ready. check all chunks that need save.` Ctrl+C saves and logs `Log file closed` within a second,
  then the Wine process lingers 20+ s: the stop hook moves on at that line. The log writes ~20 `CheckSaveLayer`
  lines per second during saves; `start.sh` filters them. XP/taming/harvest/difficulty/day speed cannot be read
  back without a client (no log line, RCON getter or A2S rule), so they are not offered.
- **A UE server can crash only because its root folder is `/game`** (The Front, JUST-105): installed by
  update-game into `/game`, it died on every boot while loading the map (`Could not find SuperStruct
  BP_GameMode_Game_C ...`, after several `Couldn't find file for package` errors), while byte-identical
  files (md5 of every file) in `/game/linux` booted every time. UE probably confuses the real path `/game`
  with its `/Game` content root. `gameservers/thefront/start.sh` hardlinks `ProjectWar/` and `Engine/` into
  `/game/.server-root` at each start (`cp -al`, no extra disk) and runs from there. Suspect this for any
  native UE server that crashes in asset loading only under `/game`.
- **The Front (`gameservers/thefront`)**: native Linux app 2334200 (3.2 GB, anonymous, same 1.5.10 build as the
  Windows app 2612550). Settings are command-line flags only (an ini-only `ServerConfig.ini` applied nothing).
  A2S_RULES on the query port shows `ServerName_s`, `FServerInfoData_HasPWD_b`, `GameMode_s` (stays `PVP`
  for `-ServerFightModeType` 0 and 1) and `BeaconPort_i`; A2S always says 200 slots. SIGTERM saves and exits
  in ~3 s; a second TERM during the save cut the log before `save game completed`, so `start.sh` does not
  forward one. It block-buffers stdout on a pipe: follow `Saved/Logs/ProjectWar.log` instead.
- **A Wine server only gets console Ctrl+C when Wine gave it a console, and Wine does that only with a
  display** (Night of the Dead, UE5): headless, `kill -INT <game pid>` killed the server at once (no
  shutdown lines, log not closed); with a private Xvfb the same SIGINT logs `Engine exit requested
  (reason: ConsoleCtrl RequestExit)` and closes the log in ~2 s. The server itself runs fine headless.
  A UE5 shipping console ignores typed commands (no `Cmd:` line, nothing runs), so winecon cannot
  type a save there.
- **A Windows server's Steam game server API may need `steamclient64.dll`, `tier0_s64.dll` and
  `vstdlib_s64.dll` next to its exe** (Night of the Dead ships them only in the install root, and
  any one missing gives "Steam Dedicated Server API failed to initialize", `[AppId: 0]`). With the
  three copies, `SteamAppId` in the environment is enough (no `steam_appid.txt`). A leftover file
  from an earlier test can make Steam init look fixed: test on a fresh volume.
- **Night of the Dead (`gameservers/nightofthedead`)**: anonymous app 1420710 (7.3 GB, UE5, distro
  Wine), lists through EOS (Redpoint), not Steam: the query port binds but never answers A2S. The
  game reads `LF/Saved/Config/ServerSettings.ini`, which the stock `StartServer.bat` overwrites from
  the root `ServerSettings.ini` at every start; `start.sh` does the same and sets its keys. At boot
  the server logs every `[GameSettings/*]` value it applies (`ApplyGameSettings ... NoWave : 1.0`),
  but prints the Custom-only values under every Difficulty preset, so the preset's effect cannot be
  read from the log (not offered). Name, passwords and slots never reach the log, even with
  VeryVerbose EOS logging. An empty server barely ticks and writes no save at all (no
  `SaveGames/` after 30+ minutes with a 5-minute autosave), so no stop save could be proven
  without a player. `Players Num : N` is logged every 10 minutes (seen only at 0). stdout is
  block-buffered: follow `LF/Saved/Logs/LF.log` (CRLF line ends).
- **Longvinter (`gameservers/longvinter`)**: anonymous native Linux app 1639880 (1.8 GB, UE5, EOS listing with
  the developer's client id/secret shipped in the install's `Saved/Config/LinuxServer/Engine.ini`). The depot
  ships its own `Longvinter/Saved/` with stale 2022 `SaveGames/*.sav`, which `validate` restores at every
  start: run with `-UserDir=/game/longvinter` and copy `Engine.ini` there. It binds only the UDP game port
  (`-Port`); no query port, no console, no RCON. SIGTERM and SIGINT exit in ~3 s **without saving**, so the
  stop loss is the autosave interval (`SavingInterval` in seconds in the `gm_longvinter` section, default 300;
  start.sh sets 120). The stock `Game.ini.default` key `Tag=` is ignored: the key is `ServerTag`. The server
  writes the settings it loaded to `Saved/SaveGames/ServerSettings-Backup.sav` (GVAS; `strings` shows them,
  ints via `od`): the best read-back without a client. libcurl floods the log with `libcurl info message
  cache` lines for each web call: start.sh filters them.
- **Wine reports every host CPU, and some engines break above 64** (Miscreated, JUST-111): distro Wine 9.0 and
  GE-Proton 9-27 both crashed at boot (`Unhandled page fault on read access to 0000000000000037`, a corrupted
  heap in `RtlAllocateHeap` called from `CrySystem.dll`, right after `CryAction.dll` loads) on the 72-CPU host
  (Wine: "only 64 supported"). `--cpuset-cpus` does not help: Wine reads the topology from `/sys`. GE-Proton's
  Wine takes `WINE_CPU_TOPOLOGY=N:cpu,cpu,...`; distro Wine ignores it. Get a backtrace of a boot crash with
  `( printf 'set $BreakOnFirstChance=0\ncont\n'; sleep 60; printf 'bt\ninfo share\nquit\n' ) | winedbg <exe> <args>`:
  `winedbg --auto` hangs when the crash holds the heap lock.
- **Miscreated (`gameservers/miscreated`)**: anonymous app 302200 (4.3 GB, CryEngine, GE-Proton Wine with
  `WINE_CPU_TOPOLOGY` from the container's CPU quota, headless). Ports follow `-sv_port`: +2 Steam query, +3 VoIP
  (UDP), +4 remote console (TCP, HTTP XML-RPC `/rpc2`, md5 challenge login; accepts an EMPTY password, so start.sh
  sets a random one per launch). Settings go in `hosting.cfg` and read back over the console (`<cvar>` prints
  `<cvar> = <value>`); `sv_motd` and `wm_disable` are locked on this build. A console Ctrl+C is ignored (with a
  console window too), the console refuses `shutdown`, and `do_shutdown` saves only after 75 s, so a stop ends the
  process: the world is SQLite (`miscreated.db`, rollback journal, committed every few minutes), so the last
  commit survives. Never open a live SQLite file a Wine server writes from Linux: Wine's file locks are invisible
  to Linux SQLite, which can even roll back a journal the server is still writing. start.sh copies db + journal
  when neither changed during the copy, integrity-checks the copy and keeps it in the backupdir. On some boots
  the server logs on to Steam before the level load and A2S answers while the map still loads, so A2S is not the
  ready signal there. `sv_maxuptime` (0.5-24 h) restarts end the process (it tries a `restart.bat` the install
  lacks): start.sh relaunches.
- **A "Windows only" app can ship a native Linux server** (Myth of Empires 1794810, JUST-65): its Windows
  depot holds `LinuxPrivateServer/` with a complete UE4 Linux server (`MOE/Binaries/Linux/MOEServer`; the
  shipped `MOEServer.sh` names a `-Linux-Shipping` binary that does not exist). It runs without Wine,
  binds 5-digit ports fine, and registers with Steam itself (no `-OutAddress`). SIGTERM tears it down
  in ~13 s without saving; the console (`-bStartShutDownServiceInPrivateServer`, Source RCON, key =
  password) `SaveWorld` saves in 0.2 s (temp file + rename). `-SteamServerName=` sets the A2S name
  (`-SessionName` alone leaves the Steam id there). A2S reports 0/0 slots with nobody on. The boot
  stalls ~33 s after `SERVER_STATE_OPENED`; ready is the first `LoadFuBenData, load level succeed`.
  It needs ~13 GB with nobody on.
- **Day of Dragons (`gameservers/dayofdragons`, JUST-78)**: anonymous native Linux app 1088320 (2.8 GB, UE 5.2,
  64-bit despite the "32-bit" label). SteamNetDriver: clients connect over Steam P2P through the query port's
  socket (A2S rule `CONMETHOD=P2P`), and nothing binds `-Port`, but both ports are advertised: mirror both.
  Settings are `Game.ini` `[/Game/_Dev/Runtime/Classes/DragonsGI.DragonsGI_C]`. The A2S rule `SSI_s` encodes
  most of them (decoded in the game README), which is how they were read back without a client. No console or
  RCON. SIGTERM exits without a save, and the process then hangs ~80 s in EOS teardown after `LogExit: Game
  engine shut down`: `start.sh` KILLs it at that line. The stop loss is the autosave interval (default 60 s).
  `iDailyRestartHour` did not exit the server.
- **A quick test image built with `COPY --chmod=755` hides a `start.sh` committed without the exec bit**
  (JUST-78: the Drone image then failed with `s6-applyuidgid: fatal: unable to exec .../start.sh: Permission
  denied`). Check `git ls-files -s gameservers/<name>/start.sh` shows `100755` before pushing.
- **A blueprint-driven UE server may publish its settings in an A2S rule.** When `strings` finds no
  setting names (they live in compressed IoStore paks), compare `A2S_RULES` (`~/scratch/j73/rules.sh`
  pattern: challenge, then 0x56) across boots that each change one key. Day of Dragons' `SSI_s` exposed
  nine settings this way.
- **A Windows server that block-buffers its console output on a pipe can run on a pty** (Cubic Odyssey,
  JUST-66: `docker logs` stayed empty for minutes). Wine treats a pty as a terminal, so lines arrive at once,
  wrapped in cursor escapes (`ESC[?25l`...) that a `sed -u` filter strips. Do NOT use util-linux `script`
  for this: it reads TERM through a signalfd, and the kernel queues a signal that is blocked even when it
  is also ignored, so the container stop's TERM reaches `script`, which kills its child ("Session
  terminated, killing shell... ...killed.") and the server without a save; `script` also resets TERM to
  the default in its child. `gameservers/cubicodyssey/pty-run.py` (python3 `pty.fork`) ignores TERM, HUP
  and INT, passes the ignore on, copies stdin (a FIFO) into the pty and turns echo off.
- **Cubic Odyssey (`gameservers/cubicodyssey`)**: anonymous free app 3858450 (1.1 GB, Windows only, distro
  Wine 9.0, headless). EOS lobby with an anonymous device id; the ready line is `Lobby Key: DS-XXXXXX`
  (repeated every 30 s), the same key on every boot from this host. Game traffic is EOS P2P: no UDP socket
  is bound until a player connects, so `make verify --port` cannot pass. The server does not create
  `save_server/0/0` and every galaxy save fails without it. Console on stdin (`quit`, `save`,
  `list players`, `key`); `quit` saves in under 0.5 s, then Wine lingers 8+ s, so the stop hook moves on
  at `[EOS SDK] Shutdown Complete`. The save files are a 4-byte length + zstd; in
  `0/0/93_sv_state.sav` byte 59 is the mode and offset 70 the seed (the settings read-back).
- **Some servers cannot save on stop at all, even with a clean exit** (Voyagers of Nera, JUST-107): a console
  Ctrl+C (private Xvfb) exits cleanly in ~4 s and closes the EOS session, but writes nothing; the shipping
  build has no save command or RCON. Bound the loss with a short autosave (`AutosaveTimerSeconds`, start.sh
  default 60) and say so in the join instructions. Prove it by comparing save mtimes before and after a stop.
- **Voyagers of Nera (`gameservers/voyagersofnera`)**: anonymous app 3937860 (8 GB, UE5, distro Wine, Redpoint EOS
  listing; the game is app 2686630). Binds UDP `-Port` and a beacon at port + 1, nothing else (no query port, no
  A2S, no RCON). Settings: `BoatGame/Saved/PersistedData/CustomConfig/CustomHostServerUserSettings.ini` (name,
  password, 1-10 slots, autosave 10-900 s), read at start and never rewritten by the server. Only the autosave can
  be read back without a client (save cadence); name, password, slots and the game rules
  (`CustomGameUserSettings.ini`) never reach the log, even with VeryVerbose online logging. The world is JSON in
  `PersistedData/<server id>/{Blue,Green}/Server/Server.txt` plus `SaveManifest.json` (alternating slots);
  `ServerElapsedTimespan` in it keeps counting across restarts (reload check, `jq`). The invite code
  (`HOSTING INVITE CODE: X`, also `Saved/DedicatedServerMagicJoinCode.txt`) changes at every start and is an
  alternative to the password, so start.sh hides it when a password is set. Ready line:
  `OnStartSessionComplete(SessionName: GameSession, bWasSuccessful: 1)`. A first install from an empty volume at
  the 15mb cap takes ~12 min (download ~2 min, then a long flush, then a ~1.5 min cold first boot).
- **A shipping UE log can hide the game's own lines; raise one category in `Engine.ini`** (TerraTech Worlds, JUST-113).
  `-LogCmds=` did nothing on that build, and it has no `-ExecCmds` (string absent from the binary), but
  `Saved/Config/<Platform>Server/Engine.ini` `[Core.Log]` `LogSaveLoad=VeryVerbose` worked. `global=Verbose`
  crashed the server at boot. To find which category a string belongs to, or what a branch tests, UE 5.4
  logs through static records in `.rdata` that point at the UTF-16 format string: find the 8-byte pointer
  to the string, then `lea reg,[rip+x]` refs to that record (small Go scanner over `debug/pe`, then
  `r2 -c "pd N @ addr"`); `r2 /r` on a 134 MB exe did not finish in 10 minutes.
- **`WINEDEBUG=+file` shows which save files a Windows server looks for**, when the docs and the help text
  disagree (TerraTech Worlds' help says `AppData/Local/TT2/WorldSaves`; the server lists
  `Z:\game\TT2\Saved\WorldSaves\*.*`). Pipe it through `grep --line-buffered` for the path. Planting
  junk files with candidate names then shows the real pattern: the server opens only the matching ones
  and logs an `Invalid world save` error for each.
- **Wine/UE cannot write `-ABSLOG=` into a FIFO** (TerraTech Worlds: 100% CPU, no socket bound, nothing
  read). Keep the log a regular file.
- **TerraTech Worlds (`gameservers/terratechworlds`)**: anonymous app 2533070 (6 GB, UE 5.4, distro Wine,
  private Xvfb only for the console; the game is app 2313330). Binds only UDP `Port`; EOS login fails without
  credentials, so no listing, no A2S, no RCON: direct IP join. Settings are `dedicated_server_config.json`
  in the install root (keys documented in the shipped `dedicated_server_attributes.txt`); `Port` and `Map`
  (`Niburu` = `Alpha_04`, `Phaeton` = procedural `ProGen`, seen in the `Browse:` line) are the only ones
  provable without a client. The world is `TT2/Saved/WorldSaves/AutoSave_Server_<Slot>_*.tera`; an empty
  server never saves (autosave "paused" every frame) and makes a new planet at each start until a player
  has played. Console Ctrl+C exits cleanly in ~2 s. No ready line at normal verbosity: start.sh prints one
  after 10 s without a new `ActivateLevel` line (the game loop starts ~5 s after the last one). Idle
  ~2.1-2.2 GB.
- **A console-subsystem Wine server gets no console from `wine X.exe` when stdout is not a terminal**
  (Desynced, JUST-117: PE subsystem 3, check with `od` at the PE header + 92). It runs, but SIGINT kills it
  unsaved, `winecon` fails with `AttachConsole: Invalid handle` and console-only lines never show. Start it
  with `wineconsole X.exe ...` plus a private Xvfb: it gets a conhost, SIGINT to its unix pid (cmdline
  `X.exe ...`, no `Z:` prefix) is a console Ctrl+C, and `winecon tail` copies the output.
- **`winecon tail` ignores console Ctrl+C** (since JUST-117; it is attached to the game's console, so a
  Ctrl+C used to end it before the game's save lines) and polls every 250 ms.
- **Start the Wine console tree with TERM ignored, not only blocked** (Desynced): a blocked TERM stays
  pending, and the stop's TERM left the server hung in Steam's shutdown after its save (`stalled
  cross-thread pipe`) until bip-stop-game killed it at 10 s. `term_ignored` in `gameservers/desynced/start.sh`
  (ignore + block TERM, ignore HUP) made the stop 1.5 s. Wine processes spawned later (conhost,
  services.exe) inherit the ignore.
- **Valve's anonymous Steamworks SDK redist (app 1007, `+@sSteamCmdForcePlatformType windows`) has the
  64-bit `steamclient64.dll`, `tier0_s64.dll` and `vstdlib_s64.dll`** a Windows server may need next to its
  exe (Desynced binds no query port without them and logs nothing). `gameservers/desynced/start.sh` installs
  it into `/game/.steamworks` per start (outside the backupdir).
- **A first-boot stop under the 15 MB/s test write cap is not a real stop measurement.** Right after the first
  ready line the container's cgroup still held 1.26 GB dirty (the new Wine prefix), and a stop then blocked
  in I/O for 10+ s (Steam's shutdown writes) and `docker stop` reported "did not receive an exit event".
  Wait until `file_dirty`/`file_writeback` in `/sys/fs/cgroup/memory.stat` are ~0 before timing a stop.
- **Testing signals with `pgrep -f <pattern>` inside `docker exec bash -c "..."` matches that bash itself**
  (its command line holds the pattern): a TERM "bisect" killed its own shell before the Ctrl+C and blamed
  the wrong process. Use a bracket pattern (`c[o]nhost`) or `pgrep -x`.
- **Desynced (`gameservers/desynced`)**: anonymous app 2943070 (110 MB, UE 5, distro Wine, the game is app
  1450900). Settings only on the command line, single-quoted JSON (`-SessionSettings`, `-GameSettings`);
  the server swaps `'` for `"` and parses JSON, so escape quotes as `\u0022`/`\u0027`. GameSettings count
  only for a new world and live in the save (decodable: `DSSG` + zlib, values before keys, little-endian).
  It echoes SessionSettings with the password at boot: masked. UDP game + query port, both mirrored; A2S
  works with the Steam DLLs. No ready line: start.sh prints one after the Freeplay Lua package (and
  `Successfully loaded save game`). An empty server does not autosave; Ctrl+C saves in 0.25 s. Idle 0.42-0.51 GB.
- **Alchemy Factory (`gameservers/alchemyfactory`, JUST-110)**: anonymous app 4550060 (520 MB, UE 5.7, distro Wine,
  headless works but a private Xvfb gives the console Ctrl+C; the game is app 3669570). `ServerConfig.ini` is read from
  `-ServerConfig=<path>` (start.sh keeps it in `/game/.bipops`, mode 600). The server logs every loaded value at boot,
  **the admin password in clear** (`adminPwd=...`): masked. Values are read raw to the line end (`;`, `#`, `=` stay
  literal), the name is cut at 31 characters, `max_clients` has no cap (100 was applied). With `server_relay=0` it
  advertises `<public ip>:<port>` (mirror both ports) and lists in the Steam master list; the "join code" is just
  base36 of that address (prefix `P` for direct IP), so it is stable per address and no secret. Console Ctrl+C exits
  in ~1.5 s **without saving**; `/save` exists only in the game chat. `autosave_mode` 1/2 are 5/10-minute timers
  from the start, plus a save at each new in-game day; three rotating `AutoSave0..2.sav` slots per world.
  `session created OK` comes ~2 s before the saved world loads (`[SaveLoadPerf] DecodeSegmented`): start.sh prints
  its ready line after both. Each start leaves a `Saved/Config/CrashReportClient/UECC-*` folder: pruned to three.
- **DeadPoly (`gameservers/deadpoly`, JUST-109)**: anonymous app 2208380 (~950 MB, UE 5.6, distro Wine, headless; the
  game is app 1621070). Redpoint EOS with the developer's client shipped in the game (no key of ours), run with `-nosteam`
  as the vendor does; binds only UDP `-Port` (no query port, A2S or RCON). Settings: `Saved/Config/WindowsServer/Game.ini`
  `[/Game/DeadPoly/BP_Game.BP_Game_C]` (vendor template in `Saved/1 RENAME Config`, read it: `Mode` 0=PvP 1=PvE
  2=NoRaid, `PlayerSlots` max 50, `TravelOff` locked per world, `Admins="<id>"` repeated keys). No setting reaches the log,
  even at VeryVerbose, and the save is Oodle-compressed EasyMultiSave, so nothing is readable without a client.
  **No save on stop:** a console Ctrl+C kills the GUI-subsystem exe at once with `wine` and with `wineconsole`, with or
  without Xvfb; the vendor notes say the same (5-minute rollback). Autosave every 5 min also on an empty server
  (`Auto-Backup successful: Server_bak0/...` ... `Level and Game Actors have been saved`, ~0.15 s). Ready is
  `CreateSession: Successfully created session`, ~15 s after `World loaded`. Idle ~4.9 GB.
- **Swords 'n Magic and Stuff (`gameservers/swordsnmagic`, JUST-112)**: anonymous app 2058450 (1.5 GB, UE 4.26, distro Wine,
  headless, no VC++ redist needed; the game is app 810040). Read `SNM2020/Content/Docs/Dedicated-Server-README.txt`. Settings
  come from `SNM_*` env vars, which win over `Game.ini`, so start.sh re-exports checked values under the same names. The
  server refuses to start (logs `Stopping dedicated server`, then Steam's file writer can keep the process up) without an
  owner (any non-empty text passes; start.sh passes `0` = nobody) or with a name that is not 2-5 unique words from
  `Saved/Logs/Allowed-Words.txt` (split at spaces, so two-word places never pass). It prints its session config with
  **the password in clear** (masked) and publishes the password in A2S rules (`Password_s`; the A2S password flag stays 0):
  the game's password is not secret. A2S rules also show name, owner, `PlayerCount_i`, `ServerId_s`. The UE log file
  lags up to ~30 s without `-FORCELOGFLUSH`. World `SaveGames/Global_{A,B}.Data` written in turn every ~60 s, also
  empty; no save on stop (Ctrl+C closes the log, writes nothing). Ready: `Succeeded to create Steam session`. Idle 1.75 GB.
  The daily reset (`DaysUntilReset`, min 1) is deferred 24 h when the server starts < 3 h before the reset time, so
  testing it takes a 3+ hour run. It runs inside the process (~18 s, same pid, warnings 60/30/5/1 min, ends with
  `Steam updated with server running; players should be able to join.`, no new session line), and an empty world's
  save held the same entries after it (sorted `strings` identical).
- **Dead Matter (`gameservers/deadmatter`, JUST-116)**: anonymous app 2584780 (6.7 GB, UE 5.2.1, distro Wine, headless; the
  game is app 2184150, no update since 2024-03). Ships no Steam client files: without Valve's Steamworks redist (app 1007,
  as Desynced) it logs `Steam Dedicated Server API failed to initialize` and runs offline; with it, it signs in as an
  anonymous game server (no owner login needed, contrary to an old guide). The dedicated server loads all 5234 world
  partition cells at boot: 10-15 minutes to ready and ~19 GiB resident and ~3 cores with nobody on. The log is
  ~150,000 lines per boot (start.sh drops the per-object ones). The world is ~34,000 per-object JSON documents under
  `Saved/DM/Document/48` written as objects change; Ctrl+C exits at once with no save lines. The world JSON keeps its own
  copy of the session settings (`DMGameSession/<id>.json`, loaded after Game.ini), so start.sh writes both.
  `-SteamServerName=` with spaces as one argv element sets the A2S name (without it A2S shows the Steam ID). The UE log
  frame number (`[  0]` during the map load) tells the last `RegisterServer` line from the two early ones. The game signs
  in to Steam only after the map load and UE gives `FOnlineAsyncTaskSteamCreateServer` 15 s: a slow sign-in (first boot
  under the 15 MB/s cap, CM pings timing out in `Binaries/Win64/logs/connection_log_<port>.txt`) leaves it unlisted for
  good (the game's retries fail too), so start.sh relaunches on `CreateServer bWasSuccessful: 0` and prints its ready line
  only when A2S answers (perl UDP probe). Check that Steam log, not only the UE log, when a Steam server is not listed.
- **Factorio (`gameservers/factorio`, JUST-129)**: Wube's free headless build from factorio.com (not Steam); the terms
  explicitly allow a paid hosting service on it. `https://factorio.com/api/latest-releases` gives the stable version and
  `https://factorio.com/download/sha256sums/` the checksums; `install.sh` swaps a checked build in only after its own
  `--version` matches, and never installs a version older than the one that last ran the world. The headless build turns
  the paid expansion mods (`space-age`, `quality`, `elevated-rails`, `recycler`) ON by default, so base-game players
  could not join: `start.sh` writes `mod-list.json` itself. An expansion world loaded with the expansion off is
  silently migrated (content dropped on the next save), so the expansion stays on once a world has had it.
  `server-settings.json` `allow_commands` must be a JSON string (`"true"`, not `true`: "Value must be a string",
  the server refuses to host). RCON `/config get <name>` reads most live settings back, `/seed` the seed; `/c` and
  `/sc` turn off achievements, `/players online count` does not. SIGTERM saves (`<save>.tmp.zip`, renamed when
  complete) and exits; a KILL mid-save leaves the previous save whole. With player verification on, the server
  exits at boot if `auth.factorio.com` is unreachable. A raw handshake packet to the game port gets a 9-byte reply,
  a usable reachability probe without a client (UDP payload `02 02 01 1c 8d 58 01 00 11 22 33 44`: type 2
  ConnectionRequest, any version bytes, a 4-byte request id).
- **Vintage Story (`gameservers/vintagestory`, JUST-130)**: Anego's Linux server from `cdn.vintagestory.at` (not Steam).
  `https://api.vintagestory.at/stable.json` lists every stable release with the server archive's md5. The server is a
  framework-dependent .NET app (10.0 for 1.22, 8.0 for 1.21): `install.sh` reads the channel from the new build's
  `VintagestoryServer.runtimeconfig.json` and installs that channel's newest runtime from Microsoft's
  `release-metadata/<channel>/releases.json` (sha512) before swapping the game. `--version` prints a bare `1.22.8` with no
  banner and no newline. The console reads stdin but takes everything waiting in the pipe as ONE command: write one
  command, then pause (~1-2 s). `/serverconfig <key>` reads live settings back; `/op <name>` resolves a never-joined
  account through the auth server. `WhitelistMode` Default (0) means ON for a dedicated server since 1.20 (owner locked
  out): set 1 (Off). Seed, play style and `WorldConfiguration.worldWidth` count only at world creation; the first boot's
  `World size =` line is printed before they apply, the reload's line shows the real size. The world is SQLite in WAL
  mode: never back up the live file; Python's `sqlite3` online backup API copies it consistently while the native server
  writes (Linux locks are shared here, unlike Wine). After a clean exit the WAL is merged, so a hard link is a free
  consistent copy. In bash, a default like `${VAR:-Welcome {0}, ...}` ends at the first `}`: keep such defaults in a
  variable.
- **Luanti (`gameservers/luanti`, JUST-132)**: no plain Linux server download exists (the official image is Alpine/musl,
  Ubuntu's package is 5.8), so the Dockerfile stage `luanti-builder` builds the tag (checked against its commit) into
  `/opt/luanti`; bump `LUANTI_VERSION`/`LUANTI_COMMIT` together. Games come from ContentDB
  (`/api/packages/<author>/<name>/releases/` lists `sha256`, `url` and `min_minetest_version` per release). A game
  folder named `*_game` gets the gameid without the suffix (`minetest_game` -> `minetest`). The engine reads
  `key = value` split at the first `=`; a value `{` opens a group and `"""` a multi-line value, so drop those and all
  control characters. Whoever first joins as `name` owns the admin account: write the account (SRP verifier, see
  `luanti-db.py`) into `auth.sqlite` before the first start. The admin's privileges are stored in the account, so
  reset them when the admin name changes. `server_announce` registers the inside port: keep it off. SIGTERM saves in
  ~1.5-3 s. The engine gives up on a database locked for 3 s (`BUSY_FATAL_TRESHOLD`): keep live copies short.
  **A real headless client works for join tests**: build the client from the same tag in a test-only image
  (`BUILD_CLIENT=TRUE`, needs `libzip-dev`, SDL2, GL and freetype headers) and run
  `luanti --go --address <ip> --port <p> --name <n> --password <pw>` with `video_driver=null` in its config
  (5.10 also needs `enable_shaders=false`); it proves joins, passwords, slot limits and the player count. A
  test-only world mod (`world/worldmods/<mod>`, copied in with `docker cp`, removed afterwards) can log
  `core.settings` values and player state to read settings back on the running server.
- **OpenTTD (`gameservers/openttd`, JUST-134)**: generic Linux build and OpenGFX from `cdn.openttd.org` (`latest.yaml`
  per category, `manifest.yaml` per release with sha256). Parse those YAML files with awk: the image's `yq` is the Python
  jq wrapper (no `strenv`) and reads `16.0` as a number. With `-c <dir>/openttd.cfg` that dir is OpenTTD's personal dir.
  **SIGTERM exits without a save**: run it TERM-blocked and send console `save <name>`, then `quit`; "Map successfully
  saved" is printed before the threaded save is written, and `quit` waits for it. The dedicated console reads stdin with
  `select()` + `fgets()`, so of two lines written together the second waits in stdio's buffer until the next write:
  send one command at a time and nudge with empty lines (a no-op) until the reply shows. `Listening on ... (IPv4)` comes
  before map generation; the first answer to console `server_info` comes after it. OpenTTD reads `private.cfg` and
  `secrets.cfg` only when `openttd.cfg` has `[version] ini_version` >= 1, so on a first start the join password must also go
  into `openttd.cfg` (OpenTTD moves it at exit). Game settings live in the save: `setting <name> <value>` on the console
  changes breakdowns/disasters on a loaded map, inflation is refused in network games. Saves are written in place:
  `openttd -q <save>` reads a whole save and fails on a cut one. A second OpenTTD with `-v null:ticks=2000000000 -s null
  -m null -n host:port` joins as a real client for join, password, slot and count tests. Player text lines start with U+200E.
- **OpenRCT2 (`gameservers/openrct2`, JUST-136)**: headless `openrct2-cli` runs with no RollerCoaster Tycoon files and
  never loads object images (`ImageTable::ReadJson` skips them), so object image data can be stripped. Headless allows
  only opening a park (no editor, no title): a new park is made by a single-player run with a plugin that edits a park
  (`openrct2-cli <park> --headless`, `network.mode === 'none'`, game state freely mutable). Game actions from a plugin
  run on the NEXT tick (callbacks too): sequence steps one per `interval.tick`. The stdin console is a REPL that only
  starts on a TTY; stdout is block-buffered without one (use `stdbuf -oL`). In a server, `context.saveGame` throws
  "Game state is not mutable" except inside a mutable hook (`interval.tick`, `interval.day`). Headless servers list
  the server itself in `network.players`. Plugin type `local` is never sent to clients. `openrct2-cli join --headless`
  connects TCP but never authenticates (no usable headless client): test joins with ~/scratch/j136/tools/rct2bot.py
  (packet header `ORT2` v2, RSA-SHA256 token signature, PKCS1 PEM pubkey). Surface `ownership` 0x02 = land owned in 0.5
  (not RCT2's 0x20). A park entrance's `direction` is the way guests walk IN and it needs a path on both sides; a peep
  spawn's direction points at the map edge (guests walk the reverse). Shrinking the map (`mapchangesize`) drops spawns
  on removed tiles. `parkinfo objects <file>` aborts (core dump) on a cut file: `ulimit -c 0` first. Default group of
  new players is Spectator (chat only).
- **TES3MP (`gameservers/tes3mp`, JUST-151)**: release 0.8.1 (2022) is still the newest; the Linux server package runs
  with no Morrowind files and needs only `libluajit-5.1.so.2` from the image (Boost 1.67 is bundled). Settings are
  OpenMW's `.cfg` parser: the value is the rest of the line, trimmed (no escapes; drop control characters). The server
  tees stdout into `$HOME/.config/openmw/tes3mp-server-<time>.log` (HOME points at /tmp/tes3mp). It logs a refused
  join password (`Wrong server password <text> used by client at <ip>|<port>`, the text may hold line breaks) and all
  chat; `tes3mp-config.py filter` hides the first and ignores TERM so the server's exit lines still get through.
  CoreScripts `customScripts.lua` is required before `OnServerInit`, so a script there can set `config.*`; the
  engine calls the Lua globals `OnPlayerConnect`/`OnPlayerDisconnect` by name, so they can be wrapped after
  `OnServerPostInit`. `OnPlayerDisconnect` handlers run only for logged-in players and a kick inside
  `OnPlayerConnect` skips it, so count connections yourself. SIGTERM runs `OnServerExit` ("Quitting peacefully.");
  stock CoreScripts saves nothing there (world time, for one, is only in memory between hour changes). Accounts
  are written when character generation ends (`ID_PLAYER_CHARGEN` with current == end stage), not at registration.
  Password dialogs are hashed by the client (`sha(h + sha(sha(h)))`, `h = sha(pw)`), so a `PasswordDialog` is a safe
  way to take a secret. Stock CoreScripts allows unlimited login guesses per connection. Test joins need no
  Morrowind: ~/scratch/j151/tools/bot (CrabNet commit 19e66190e8 + hand-built 0.8.1 packets, builds on
  ubuntu:jammy, not noble); connection password = "0.8.1" + "10" + OpenMW commit hash from `resources/version`.
  Through `172.17.0.1:<hostport>` every test client arrives from the Docker gateway IP (hits `maxClientsPerIP`).
- **Mindustry (`gameservers/mindustry`) runs Java under `-Xrs` with TERM/INT blocked.** A TERM ends the server at
  once (exit 143, no save, no output); with the signals blocked (perl `sigprocmask`) and `-Xrs` (the JVM installs no
  handler of its own for them) `bip-stop-game`'s TERM is ignored and the trap's console save runs. Its console `js <expr>` (Rhino, with
  `Vars`, `Core`, `Groups`, `Administration`, `Packages`) runs on the server thread and logs the result as one `[I]`
  line: use it to read files (`Core.files.absolute(p).readString()`) and to tag replies with a per-launch nonce. A
  connection over `playerlimit` is closed at TCP level and logged as "IP marked as a potential DOS attack". A headless
  test client can be built from `server-release.jar` itself (`net.connect`, own StreamBegin/StreamChunk assembly,
  `Call.connectConfirm` after `NetworkIO.loadWorld`); `net.pingHost` reads back name, description, map, wave and
  limit. Autosaves only tick while the game is playing (not while `autoPause` holds an empty server).
- **DDNet (`gameservers/ddnet`, JUST-141)**: Linux build from `https://ddnet.org/downloads/` (no GitHub releases;
  `update.ddnet.org/update.json` lists versions newest first, `sha256sums.txt` the checksums). The server reads
  `autoexec_server.cfg` from its user dir (`$XDG_DATA_HOME/ddnet`) before `data/`; the stock one turns on cheats and
  adds a shutdown vote, so `install.sh` deletes it. Config lines are console commands: split at `;` outside quotes,
  `#` comments, only `\"` and `\\` escape inside quotes, 511-byte command buffer. With no `sv_rcon_password` the
  server makes one up and prints it in a box: always set one. **`sv_team` set in the config is lost**: with
  `sv_ddrace_tune_reset 1` every map load forces it to 1, then runs `sv_reset_file`, so put it in `reset.cfg`. Game
  settings (`CFGFLAG_GAME`) are read-only while a map runs. The first SIGTERM shuts down cleanly in ~0.2 s and resets the
  handler: a second TERM kills it, so do not re-TERM a server `bip-stop-game` already signalled. The extended info
  request (`"xe"` + 2 token bytes + `\xff\xff`, then `\xff\xff\xff\xffgie3` + 1 byte; reply `iext`) counts all
  clients exactly; the vanilla `gie3` caps at 16. **The real client runs headless** for join tests: the release's
  `DDNet` under Xvfb with `LIBGL_ALWAYS_SOFTWARE=1 gfx_backend OpenGL snd_enable 0`, the image already has the libs;
  `cl_input_fifo <path>` drives its console (`rcon_auth`, `rcon`, `callvote option "<vote>"`, `say /rank x`). A
  command-line `connect` sends no password; set `password` then `connect` the same address again. `sv_input_fifo` gives
  a test server instance a console (`sv_team` with no value prints `Value: N`). `map_render` renders maps to PNG.
- **Space Station 14 (JUST-370) stopped at the licence check, not built.** The official build
  (`https://wizards.cdn.spacestation14.com/fork/wizards/manifest`: per build, client zip + per-platform server zips with
  sha256; no account needed) is fine technically (.NET 10, `Robust.Server`, `build.json` points the launcher at the CDN
  client). The server zip holds only MIT code and YAML data, but the client zip (build b344fc7, 2026-12-21) has 59 RSI
  textures (`.rsic` are PNGs with the RSI JSON in a `robusttoolbox_rsic_meta` tEXt chunk: grep `"license"`) and ~72
  `attributions.yml` entries (lobby music, lobby screens, parallaxes, voices, effects) under CC-BY-NC(-SA). The server's
  own prototypes select some of them (`SoundCollections/lobby.yml`, `lobbyscreens.yml`), and upstream's README says
  NC assets "will need to be removed if you wish to use this project commercially". Paid hosting needs an owner
  decision first (stock build, or a fork without NC assets plus a self-hosted client zip).
- **Veloren (JUST-131) stopped at the licence check, not built.** Code is GPL-3 and the download is fine
  technically: `https://download.veloren.net/latest/linux/x86_64/<channel>` (channels `weekly`, `nightly`; no
  account) 303s to a GitHub release asset of the `weekly`/`nightly` release, and GitHub's asset `digest` gives the
  sha256 (`gh api repos/veloren/veloren/releases/tags/weekly`); `/version/linux/x86_64/<channel>` gives the build's
  commit. One 513 MB zip holds `veloren-server-cli`, `veloren-voxygen` (client) and `assets/` (voxygen 415 MB, the
  rest common/world/server). `assets/credits.ron` marks 11 entries CC-BY-NC-SA 4.0, all under `assets/voxygen/`:
  8 GeekyGami soundtrack .ogg files (one listed twice), the `glider/vroom.vox` glider and Supa's 10 ingot models and
  wood log recolour (the credit paths are stale: the models are `voxel/item/mineral/ingot/*.vox`). Their notes only
  waive NC for gameplay media and official releases. The server binary has no `voxygen` string, so a server could
  run from `veloren-server-cli` + `assets/{common,server,world}` without the NC files, but players' own clients
  play them. Paid hosting needs an owner decision first. auth.veloren.net publishes no rules for other servers.
- **Unvanquished (JUST-371, dropped)**: **dropped by owner decision on 2026-12-31** because three stock maps carry non-commercial files (licence only; the build and join tests worked). `gameservers/unvanquished` was removed; the code is in git history (commits `940c895`, `b1048d0`). Findings kept for reference: GitHub release `v0.56.2` has one `unvanquished_<v>.zip`
  (627 MB, ~15 s here; `.sha512sum` next to it) holding per-system engine zips (`linux-amd64.zip`: `daemonded`,
  `nacl_helper_bootstrap`, `nacl_loader`, `irt_core-amd64.nexe` are all the server needs) and `pkg/*.dpk` (zip files,
  each listed in `pkg/md5sums`). **Licence: three stock maps carry non-commercial files** (`map-perseus` and `map-yocto`
  ship Lunaran's q4power textures, "You MAY NOT commercially exploit"; `map-chasm` a CC BY-NC sound), so only the
  other eight map dpks were installed in the test build. That keeps the version match: the server's pure
  list (`sv_paks`) names only what it loads, and a real 0.56.2 client with all eleven maps joins and follows map
  changes. A map loads only from its `map-<name>` dpk (a loose `maps/x.bsp` in the homepath gives `Can't find map`),
  and `callvote map <x>` checks the map exists. The engine also searches `<homepath>/pkg`: keep it empty. **The stock
  `maprotation.cfg` lives in the base dpk and wins over the homepath copy**; it names perseus/yocto and fails to
  load, so the rotation is done with `g_nextMap` in `<homepath>/config/map/<map>.cfg` (run at every map load,
  after `default.cfg`). Console syntax: `$name$` expands inside quotes; `\"`, `\\`, `\$`, `\;` escape inside quotes.
  `sv_hostname` must not hold `\ ; "` (info string). The cvar list command is `listCvars` (not `cvarlist`).
  SIGTERM quits cleanly (also when the NaCl child gets TERM too). NaCl works in a default container as a normal user.
  `daemonded` without `-nocrashhandler` exits at once if `crash_server` is missing. **A taken port silently moves to
  the next one** (`Opening IP socket: ...:27961`); `getinfo` `clients` counts humans only (`bots` apart). Bots use
  `sv_maxclients` slots. `server.private 0` heartbeats from behind NAT never got listed by the masters. **The real
  client runs headless** for join tests: `daemon` from `linux-amd64.zip` under Xvfb with `LIBGL_ALWAYS_SOFTWARE=1`,
  `-homepath` per client, console commands on stdin through a FIFO (`team humans`, `callvote map vega`, `vote yes`);
  helpers `~/scratch/j371/{cl,ccon,run,waitready}.sh` in the agent sandbox.
- **Xonotic (`gameservers/xonotic`, JUST-140)**: official release zip only (`https://dl.xonotic.org/xonotic-<v>.zip`,
  1.24 GB, client + server for all systems; `<v>.sha512` next to it, no signature, no "latest" index, so version and sha512
  are pinned in `install.sh`). The engine picks its game from the **executable name**: a renamed client binary starts as
  "DarkPlaces-Quake" and finds no maps. `-userdir D` puts the config search path at `D/data/`. **SIGTERM kills it at
  once with no save** (no handler): run it with TERM ignored and type `quit` on the stdin console. A dedicated server
  **never writes config.cfg** (`Host_SaveConfig` skips `ca_dedicated`), so `g_banned_list` bans are lost at restart
  unless saved elsewhere (start.sh echoes it with a per-launch nonce). The stock `quake.rc` runs `crypto_keygen 0
  https://ca.xonotic.org/...` after the command line but before `serverconfig`: `+set cl_curl_enabled 0` on the
  command line is the only way to stop that request (`cl_curl_enabled` gates every libcurl use, server side too).
  Console values: `$name` expands **inside quotes too** (`$$` = `$`). The 0.8.6 **client runs the server name inside a
  quoted command of its own**: a `"` in `hostname` ends it and the rest runs on every joining client (`a"; quit; echo
  "b` made the real client quit). Rcon passwords are space-separated lists. `sys_colortranslation 0` strips colour
  codes (2 keeps them). `getinfo` replies count `clients` and `bots` separately. **The real client runs headless** for
  join tests: `xonotic-linux64-glx` (or `-sdl`) from the zip, keeping its name, under Xvfb with
  `LIBGL_ALWAYS_SOFTWARE=1 -nosound`, `-basedir` on a read-only mount of a test server's game volume; command-line
  `+` args with spaces are not re-quoted, so put `defer N "rcon ..."` lines in a cfg in its userdir and `+exec` it.
  Bots join only while a human is on (`bot_join_empty 0`). `gametype X` waits for the match end; `gametype X` then
  `map <m>` switches at once.
- **OpenRA (`gameservers/openra`, JUST-135)**: the GitHub release has one Linux AppImage per game (`ra`, `cnc`, `d2k`; no
  digest in the API, but each `.zsync` next to it names the file's SHA-1) holding the engine with a self-contained .NET 6
  runtime and `OpenRA.Server`. `<AppImage> --appimage-extract 'usr/lib/openra/*'` works as bipops without FUSE (the image
  has no `unsquashfs`). The server needs no EA content; it runs from code, `*.yaml`/`*.lua`/`*.ftl` and the maps, but every
  folder `mod.yaml` mounts must exist (even empty) and all root DLLs must stay (`DiscordRPC.dll` is loaded by the mod
  manifest). A map's hash covers only `map.yaml`, `map.bin`, `map.png` and Lua, so other files in a map folder can go.
  `OpenRA.Utility <mod> --check-yaml` lints a tree and `--map-hash <map>` prints a map's uid (it takes no `Engine.*`
  args). The server reads `<SupportDir>/settings.yaml` (MiniYaml: `#` comments unless `\#`, values trimmed) before the
  command line: put the password there. It prints `[time] ...` lines on stdout and logs to `<SupportDir>/Logs`, rewritten
  per launch. It never exits after a match (it opens a new lobby in-process) but **crashes** (`OrderBuffer.Start`
  index out of range) when a lobby admin starts while every client is still "not loaded" (all get dropped).
  **Ready and players from the LAN beacon**: UDP 35891, probe = 2-byte BE length + `OpenRALANGame`, reply = that prefix,
  2-byte port, length-prefixed MiniYaml game record with `Players` (humans in slots), `Spectators`, `Bots`, `State`
  (1 lobby, 2 playing). **A test client works without the game's content or a screen**: a .NET 8 console app referencing the
  release's `OpenRA.Game.dll` (+ its other managed DLLs next to it, no `deps.json`) speaks the protocol with
  `HandshakeResponse`, `Order.Command("state NotReady")`, `Order.Command("startgame")` and empty `OrderPacket` frames +
  `OrderIO.SerializeSync` per net frame; it proved joins, passwords, version mismatch, settings and counts (helpers
  `~/scratch/j135/bot`, `~/scratch/j135/tools/bot.sh` in the agent sandbox). Players can join only in the lobby.
- **Hypersomnia (`gameservers/hypersomnia`, JUST-372)**: the headless server is
  `https://hypersomnia.io/builds/latest/Hypersomnia-Headless.AppImage` with a detached `.sig` (SSH signature, namespace
  `self_updater`, key in the game's `src/signing_keys.h`); `version-Headless-AppImage.txt` names the version and
  `Hypersomnia --version-line` prints the build's own. The image now has `openssh-client` for `ssh-keygen -Y verify`.
  `--appimage-extract` works as bipops; the server needs no libraries beyond the image's and writes `navmesh.nav` into
  its own `content/arenas/*` (keep the install writable). **`runtime_prefs.json` wins over `conf.d/` and env vars on
  every start, and the game writes its whole effective `server` section there (name, map...), not only panel
  changes**: without cutting it down, a setting changed on the site never applies after the first start. The game reads
  `HYPERSOMNIA_*` env vars itself (and warns on unknown ones), so start it with `env -i`. `MASTER_RCON` admins can set
  every `server` variable from the panel (server list host, community map URL): offer only `RCON`. **Bot quota** is a
  team fill (total split per team, rounded up; humans replace bots) and is ignored for non-zero values while the bot
  difficulty is `PROGRESSIVE` (the default). **Heartbeat on ping** (UDP to the game port): byte 200, byte 3, u64
  sequence, padded to 1200 bytes; reply header is 24 bytes (padding after two u16s), then u32-length strings name,
  arena, mode, then u8 humans, online, slots; `require_password` and `speed_hundredths` follow later (the bytes before
  the speed/bullet/zoom triple). **The real client joins headless**: `Hypersomnia.AppImage` unpacked in a bipops-image
  container, Xvfb + `LIBGL_ALWAYS_SOFTWARE=1 ALSOFT_DRIVERS=null` (without it the client exits: no OpenAL context),
  `--connect <addr>,0x<server key>` plus `user/.keys/server_passwords.json` (`[{"key":"0x..","password":".."}]`) for a
  password, nickname via `user/conf.d/*.json`. Its account id is `key_<hex>` from its log ("Connecting as ...").
  Xvfb `-fbdir` gives screenshots (XWD). Helper: `~/scratch/j372/tools/client.sh` in the agent sandbox.
- **Hurry Curry! (`gameservers/hurrycurry`, JUST-374)**: no checksummed server download a script can fetch (Codeberg's
  API answered 403 to plain curl; a browser User-Agent is refused by the agent's permission check, do not spoof one), so
  the server and data are built from the tag in the Dockerfile (`rust:1.95.0-bookworm`, cargo ~25 s; data recipes via
  `node data/recipes/default.js`). **Upstream 3.1.2 does the WebSocket handshake inside its accept loop with no time
  limit: one TCP connection that sends nothing blocks every later join** (`server.patch` fixes it; check new tags before
  dropping the patch). A patched AGPL server must offer its source to players: the MOTD (shown on the lobby screen)
  always ends with the source link. The server kicks a connection that sends no `keepalive` for ~11 s, so a probe or
  test client must send one every second; connections without a player are spectators (server `spectator_count`
  broadcast, sent the tick after a connect). Vote commands have a 5 s cooldown from the join; unlisted maps (`tag`,
  `ctf`) fail to load; a scored game is the map's 420 s default. Test helpers (scripted players, spectators):
  `~/scratch/j374/tools/{player,spectate}.py` in the agent sandbox.
- **svc-metrics ready-only mode**: `strategy: none` plus `ready.log_pattern` reports the boot phase
  from the log (`ready` on the pattern, else after 10 minutes) but never `server_ready`, so idle
  shutoff stays off for a game whose player count is not proven yet. It follows
  `logregex.log_file` when a logregex block is kept in the config, else the s6 game log.

## Releasing

Releases go through Drone on a git tag. No local Docker login is needed:

```sh
git fetch origin --tags && git rebase origin/main   # tags must be current
git tag -a vX.Y.Z -m "vX.Y.Z" && git push origin vX.Y.Z
```

- **Every image version is a git tag.** Each `justmiles/bipops:X.Y.Z` must have an annotated
  `vX.Y.Z` git tag on the commit it was built from, and that commit must be on `origin/main`.
  Never publish a version any other way.
- Never move, delete or reuse a pushed tag. If a release is bad, cut the next patch.
- Drone publishes `justmiles/bipops:X.Y.Z` **without the `v`**, plus `sha-<short>`.
  `justmiles/bipops:vX.Y.Z` never exists. bipops-ui HCLs pin the bare `X.Y.Z`.
- The tag pipeline can show red while `X.Y.Z` did publish (the `X.Y`/`X` alias step is flaky).
  Check Docker Hub, not the build status:
  `curl -s https://hub.docker.com/v2/repositories/justmiles/bipops/tags/X.Y.Z | jq .name`.
- Version bump: minor for a new game or runtime feature, patch for a fix.
- A release changes nothing for customers until bipops-ui repins the game HCLs to the new tag
  and applies them to prod (`bipopsd game-configs apply`, see bipops-ui `AGENTS.md`). Existing
  servers pick up a new image only on their next start.
- `make publish TAG=X.Y.Z` is the manual fallback for when Drone is down, and needs Docker Hub
  credentials. Push the matching `vX.Y.Z` git tag first. The fallback does not replace the tag.

## Definition of Done

An issue moves to the `completed` column only when every line that applies is true. Otherwise
leave it in progress and name the open line in the comment.

| Change touches | Done means |
| -------------- | ---------- |
| Anything | Committed and pushed to `main`. `make build` succeeded. |
| A game definition or runtime script | `make verify GAMESERVER=<name>` passes, the image is released (see Releasing), and the tag exists on Docker Hub. |
| Behavior customers see | bipops-ui pins the new tag for the affected games, the HCL is applied to prod, and a server started on the new image shows the fix in its Loki logs (`{job_name="<server_id>"}`). |
| A new game | It also needs a real client to join before the catalog issue counts as Human verified. An agent stops at In App and says so. |

## s6-overlay Service Definitions

Services live under `s6-overlay/s6-rc.d/`. Each service directory contains:

- `type` — either `oneshot` or `longrun`
- `run` — the run script (for longrun services, this runs as PID 1 of the service)
- `up` — the command to execute (for oneshot services)
- `scripts/` — actual script logic (called by `run`/`up`)
- `dependencies.d/` — empty files named after services this depends on
- `conf.d/` — configuration file templates

The dependency chain is: `update-user` → `update-steamcmd` → `update-game` → `configure-game` → `svc-x11`, `svc-ofelia`.
`svc-metrics` depends only on `update-user`, so it can report while the game installs.

The `user` bundle in `s6-overlay/s6-rc.d/user/contents.d/` lists all services that should start.

### Adding a New s6 Service

1. Create directory `s6-overlay/s6-rc.d/svc-<name>/`
2. Add `type` file (`longrun` or `oneshot`)
3. Add `run` script
4. Add dependency files in `dependencies.d/`
5. Add an empty file `s6-overlay/s6-rc.d/user/contents.d/svc-<name>` to register it

## Backup System

- **Scheduler**: ofelia (cron-like, runs as a longrun s6 service)
- **Backup tool**: rsnapshot (rotating incremental backups via rsync)
- **Schedule**: every 10min (`latest`), hourly, daily, weekly
- **Retention**: configurable via `BIPOPS_BACKUP_RETENTION_HOURLY`, `BIPOPS_BACKUP_RETENTION_DAILY`, `BIPOPS_BACKUP_RETENTION_WEEKLY` env vars (default: 3 each)
- **Backup source**: `backupdir` from `.bip-ops.yaml`
- **Backup destination**: `/backups/snapshots/`
- **Taking a snapshot**: always `bip-backup` (as `bipops`; ofelia's `latest` job, `POST /api/backups`
  and the stop backup). rsnapshot runs with `sync_first`: `rsnapshot sync` copies `backupdir` into
  `/backups/snapshots/.sync`, then `rsnapshot latest` only rotates (renames + `cp -al .sync latest.0`).
  A TERM during the sync stops it and skips the rotation, so `latest.N` stay intact and restorable
  (the next sync repairs `.sync`); a TERM during the rotation waits for it. Never call
  `rsnapshot latest` alone: with `sync_first` it would snapshot a stale `.sync`. `hourly`/`daily`/
  `weekly` still rotate from `latest`. A `flock` on `/tmp/bip-backup.lock` keeps one at a time.
- **On shutdown**: `bip-ops.sh` takes the stop backup after the game has exited (see Testing a stop).
  A 3 GB backupdir syncs in about 7 s from scratch and about 1 s when only the save changed.

### Management API (svc-metrics)

`svc-metrics` also serves a management API on the same port as `/metrics`. It runs even when the
metrics strategy is `none`.

Bind rule (fail closed): with `BIPOPS_API_TOKEN` set, the API listens on all interfaces
(`0.0.0.0:9091` by default, override with `BIPOPS_API_ADDR`) and every `/api/*` call must carry
`Authorization: Bearer <token>`. Without a token it is forced to loopback. The platform derives the
token per server as HMAC-SHA256 of the server id keyed with its runtime secret (falls back to the
JWT secret) and passes it to the container at provision time. Terraform maps a random static host
port to the container port; there is no router port forward, so only the private network reaches it.

| Endpoint | Purpose |
|----------|---------|
| `GET /api/status` | game, phase, players, ready, backupdir, busy |
| `GET /api/backups` | list snapshots (name, type, time, size) |
| `POST /api/backups` | back up now (async job, `bip-backup`) |
| `POST /api/backups/{name}/restore` | async restore job (`scripts/bip-restore.sh`) |

Both `POST` routes return 409 until the game has been launched, so neither can run while game
files are still being installed.
| `GET /api/backups/{name}/export` | stream tar.gz: `backup/` (snapshot) + `configs/` (generated) |
| `GET /api/jobs`, `GET /api/jobs/{id}` | job status/output |

Restore sets `/run/bipops-maintenance`, hard-link stages the snapshot to
`/backups/.restore-staging-<pid>` (before the stop, see Gotchas), stops the game (`bip-stop-game`), copies current state to
`/backups/safety/<ts>` (last 3 kept), rsyncs the snapshot over `backupdir` with `--delete`, chowns,
and clears the flag; `bip-ops.sh` relaunches the game when the flag clears. One job at a time.
`backupdir` must live under `/game` (never `/backups/current`). Tests: `go test ./...` in
`svc-metrics` and `scripts/test-bip-restore.sh`.

## Environment Variables (Global)

| Variable | Default | Description |
|----------|---------|-------------|
| `BIPOPS_GAMESERVER` | `NONE` | **Required**. Name of the game server directory to run |
| `BIPOPS_UID` | `1000` | UID for the `bipops` user |
| `BIPOPS_GID` | `1000` | GID for the `bipops` group |
| `BIPOPS_VALIDATE_SERVER_FILES` | `true` | Pass `validate` flag to SteamCMD `+app_update` |
| `BIPOPS_XSERVER` | `xvfb` | X server type: `xvfb` (headless) or `xpra` (remote desktop on port 7756) |
| `STEAM_USER` | _(empty)_ | Steam username for authenticated downloads |
| `STEAM_PASSWORD` | _(empty)_ | Steam password for authenticated downloads |
| `BIPOPS_BACKUP_RETENTION_HOURLY` | `3` | Number of hourly rsnapshot backups to retain |
| `BIPOPS_BACKUP_RETENTION_DAILY` | `3` | Number of daily rsnapshot backups to retain |
| `BIPOPS_BACKUP_RETENTION_WEEKLY` | `3` | Number of weekly rsnapshot backups to retain |

## Docker Image Details

- **Base**: `ubuntu:noble`
- **User**: `bipops` (non-root, configurable UID/GID)
- **Exposed port**: `7756` (Xpra web UI, only relevant when `BIPOPS_XSERVER=xpra`)
- **Volumes**: Mount `/game` (game files) and `/backups` (backup storage)
- **Entrypoint**: `/init` (s6-overlay)
- **CMD**: `/usr/bin/bip-ops`

## Conventions & Patterns

- **Shell scripts**: Use `#!/command/with-contenv bash` for s6-overlay scripts (access to container env), `#!/bin/bash` for game-specific scripts
- **Process user**: All game processes and scheduled tasks run as the `bipops` user via `s6-setuidgid bipops`
- **Logging**: Pipe output through `s6-log -bp n3 <prefix> 1 /var/log/<name>` for structured logging
- **Config templating**: gomplate with `getenv` — always provide defaults
- **YAML parsing**: Use `yq` to read `.bip-ops.yaml` fields
- **Wine games**: Set `WINEPREFIX="/game/.wine"` and export `SteamAppId` in `start.sh`

## Git Conventions

- **Always merge to `main`.** This repo uses trunk-based development: integrate every
  change into the `main` branch. Commit directly to `main` and push to the remote `main`
  branch. This is a non-production project under rapid development, so do not hold work on
  long-lived side branches. Do not open a PR unless the issue asks for one.
- **Push over HTTPS with `GITHUB_TOKEN`**, not SSH (agent sandboxes have no SSH key or
  `known_hosts`). Keep the token out of the remote URL:
  `git -c credential.helper='!f() { echo username=x-access-token; echo "password=$GITHUB_TOKEN"; }; f' push https://github.com/justmiles/bip-ops.git HEAD:main`
  Push a release tag the same way.
- **Rebase before pushing** (`git fetch origin --tags && git rebase origin/main`). A stale
  checkout also has stale tags, so fetch tags before picking the next version.
- **Stage files explicitly.** Several agents may share one working tree. Never `git add -A`.
- Check `[ -n "$GITHUB_TOKEN" ]` (never a bare `env`, which prints secrets) before reporting that you cannot push.

## When Viewing External Sites or Documentation

Run the command `reader --image-mode none <url>` to view the contents of the webpage in stdout.
