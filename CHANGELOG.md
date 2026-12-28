# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- HumanitZ saves on stop (JUST-399): `start.sh` blocks TERM for the server, sends `save` over RCON on stop, waits for the `Game saved!` reply (up to grace - 4 s), then ends the server with SIGHUP. A stop used to lose everything since the last autosave (5 minutes by default). Without `HUMANITZ_RCON_PASS` the console now opens with a random password per launch (it stayed closed with an empty password).
- svc-metrics RCON skips an AUTH_RESPONSE packet with a body after the login (HumanitZ sends `None`), which it took as the command reply: HumanitZ reported 0 players and never became ready.

- A container stop saves the game before the stop backup (JUST-395). s6 forwards the stop to `bip-ops`, which stops the game, waits for it to exit (up to the game's `S6_KILL_GRACETIME`, default now 10000 ms), then backs up with the time left. The stop backup now holds the final save, and a stop no longer waits the full grace after the game has exited.
- Backups go through `bip-backup` (rsnapshot `sync_first`): a backup cut off by the stop deadline leaves every snapshot intact.
- `bip-stop-game` no longer TERMs ofelia, X or svc-metrics, so a restore no longer waits 60 s.

## [0.16.0] - 2026-12-10

### Changed

- `svc-metrics` starts at container boot and reports `updating`, `starting`, then `ready`, every 5s until ready. Games with no probe, or a probe that never answers, report `ready` without `server_ready`, so they are never shut off as idle.
- Backup and restore through the management API are refused until the game has been launched.

### Fixed

- Devbox-based games (Minecraft) can start: `devbox` runs as root and drops to `bipops` for the game scripts.
- Minecraft: `server.properties` renders again (invalid `\:` escape in the template).
- Minecraft runs on Java 25, which current server releases require.

## [0.15.0] - 2026-12-09

### Changed

- Management API (`/api/*`) now binds `0.0.0.0:9091` by default (override with `BIPOPS_API_ADDR`) so the platform can reach it over the node's private address. It requires `BIPOPS_API_TOKEN` (bearer token); without a token it is forced to loopback.

## [0.14.3] - 2026-12-09

### Added

- `logregex` metrics strategy: opt-in `report_names: true` shows the join/leave capture group as the player name in the BipOps player list. Default stays count-only, so games whose logs only carry a Steam ID (Necesse) remain anonymous.
- 7 Days to Die enables `report_names` (its logs carry the display name).
- Includes JUST-319: svc-metrics reports the server phase (updating/starting/ready).


## [0.14.2] - 2026-12-09

### Fixed

- 7 Days to Die player count: `logregex` now matches the real `GMSG: Player '<name>' joined/left the game` log lines. The previous `Player connected`/`Player disconnected` patterns never matched, so the count stayed at 0 and idle auto-shutoff could stop a populated server.


## [0.14.1] - 2026-12-09

### Added

- 7 Days to Die: 23 more settings are now configurable via `SDTD_*` env vars (land claims, zombie/animal caps, view distance, join rules text, website, language, reserved/admin slots, safe zone, bedrolls, creative mode, spawn-near-friend, camera mode). Defaults are unchanged.


## [0.14.0] - 2026-12-08

### Added

- Minecraft Bedrock Edition dedicated server (`minecraftbedrock`). Native Linux binary, no Steam, downloads from Mojang's official page.
- `unzip` added to base Docker image (required for Bedrock server zip extraction).
- 7 Days to Die dedicated server (`7daystodie`, env prefix `SDTD_`). Native Linux Unity build, anonymous SteamCMD download (appid 294420), headless; player count via `logregex`.


## [0.13.8] - 2026-11-16

### Fixed

- `logregex` strategy no longer reports player names. The only identifiers
  available from game logs at connect time are internal (Steam IDs), which
  should not surface in the UI. Count-only reporting is consistent with how
  the `a2s` strategy handles player identity.


## [0.13.7] - 2026-11-16

### Fixed

- Necesse `logregex` leave pattern now correctly matches the actual disconnect log
  format (`Player <steamid> ("<name>") disconnected with message: <reason>`).
  The previous pattern expected a `slot N` field that is not present, so players
  were never removed from the live-player set after disconnecting (count only ever
  went up). Both join and leave patterns now capture the Steam ID as the tracking
  key so the set stays balanced.
- `logregex` strategy no longer surfaces raw internal identifiers (e.g. Steam IDs)
  as player names in the UI. Names are now reported as `Player 1`, `Player 2`, etc.
  The Steam ID is still used internally as the join/leave key to keep the set
  consistent, but is never stored in `player_names`.


## [0.13.6] - 2026-11-16

### Fixed

- `svc-metrics` `logregex` strategy now actually follows the game log. It previously seeked to
  end-of-file and relied on `bufio.Scanner`, which does not follow a growing file, so appended
  join/leave lines were never read (player count stuck at 0) and the pre-attach readiness line
  was missed (`server_ready` stuck at 0). It now reads from the start and polls for appended
  lines, reconstructing the live player set and catching the readiness line. Also handles
  s6-log rotation. Affects Necesse (the only `logregex` game).


## [0.13.5] - 2026-11-16

### Fixed

- `svc-metrics` logs now reach container stdout (and thus Loki): added the missing `1` action
  to its `s6-log` pipeline, so the service is no longer silent like every other service was visible.
- `svc-metrics` with `strategy: none` now idles cleanly on a signal instead of hitting a bare
  `select {}` that triggered Go's "all goroutines are asleep - deadlock" panic and an s6 restart loop.


## [0.13.4] - 2026-11-16

### Added

- Enrolled the remaining game servers in `svc-metrics` by adding a `metrics:` block to each
  `gameservers/<game>/.bip-ops.yaml`. Strategy per game (fail-safe by design; no game can be
  wrongly auto-stopped): 30 use `a2s` (Steam query port), 1 uses `rcon` (HumanitZ, Valve RCON),
  7 use `none` (corekeeper, craftopia, nightingale, satisfactory, scum, starrupture, valheim).
  Necesse uses `logregex` (verified against Server.jar 1.3.3).
- Documented the `metrics:` block and `svc-metrics` strategies in `AGENTS.md`.


## [0.13.3] - 2026-11-16

### Added

- `svc-metrics` sidecar binary for idle auto-shutoff: collects active player counts via RCON,
  A2S query, or log-regex strategies; exposes metrics to `svc-shutoff` and reports server
  readiness signal


## [0.13.2] - 2026-11-15

### Fixed

- Necesse server password is no longer wrapped in quotes in `server.cfg`; Necesse reads the
  surrounding quotes literally, so a blank password rendered as `""` (not passwordless) and a
  password of `test` required joining with the literal `"test"` including quotes


## [0.13.1] - 2026-11-10

### Fixed

- Icarus dedicated server now sets its browser display name via `-SteamServerName`; the
  `ServerSettings.ini` `SessionName` key is a no-op in Icarus, so without this flag the
  server advertised its anonymous Steam ID and was unfindable by name
- Icarus binds with an explicit `-MultiHome` (defaults to `0.0.0.0`) and passes the
  game/query ports as launch args so it follows the ephemeral ports the platform assigns


## [0.13.0] - 2026-11-09

### Added

- Garry's Mod game server support (Tier-2 32-bit Source/SRCDS, appid 4020)
- Counter-Strike: Source game server support (Tier-2 32-bit SRCDS, appid 232330)
- Day of Defeat: Source game server support (Tier-2 32-bit SRCDS, appid 232290)
- Half-Life 2: Deathmatch game server support (Tier-2 32-bit SRCDS, appid 232370)
- Half-Life Deathmatch: Source game server support (Tier-2 32-bit SRCDS, appid 255470)
- Black Mesa game server support (Tier-2 32-bit SRCDS, appid 346680)
- Fistful of Frags game server support (Tier-2 32-bit SRCDS, appid 295230)

### Fixed

- configure-game.sh quotes backup/config paths so game servers whose save dir
  contains spaces (e.g. Wine AppData "Channel 3 Entertainment") no longer break
  the rsnapshot configtest at boot


## [0.12.0] - 2026-11-09

### Added

- Core Keeper game server support (Tier-2 needs-X; native Linux Unity + Xvfb, appid 1963720)


## [0.11.0] - 2026-11-08

### Added

- Insurgency: Sandstorm game server support (native Linux, SteamCMD appid 581330)
- NEBULOUS: Fleet Command game server support (native Linux, SteamCMD appid 2353090)
- Colony Survival game server support (native Linux, SteamCMD appid 748090)
- Hurtworld game server support (native Linux, SteamCMD appid 405100)
- Unturned game server support (native Linux, SteamCMD appid 1110390)
- Mordhau game server support (native Linux, SteamCMD appid 629800)
- Arma Reforger game server support (native Linux, SteamCMD appid 1874900)
- Soulmask game server support (native Linux, SteamCMD appid 3017300)
- Conan Exiles game server support (native Linux, SteamCMD appid 443030)
- Nightingale game server support (native Linux, SteamCMD appid 3796810)
- Operation: Harsh Doorstop game server support (native Linux, SteamCMD appid 950900)
- Craftopia game server support (native Linux, SteamCMD appid 1670340)


## [0.10.0] - 2026-11-08

### Added

- Team Fortress 2 game server support (native 64-bit SRCDS, anonymous SteamCMD)
- Valheim game server support (native Linux dedicated server, anonymous SteamCMD)
- Project Zomboid game server support (native Linux, bundled JRE, anonymous SteamCMD)
- Satisfactory game server support (native Linux dedicated server, anonymous SteamCMD)
- Barotrauma game server support (native 64-bit Linux, anonymous SteamCMD)
- Killing Floor 2 game server support (native 64-bit Linux UE3, anonymous SteamCMD)


## [0.9.0] - 2026-11-08

### Added

- Rust game server support (native 64-bit Linux dedicated server, anonymous SteamCMD)


## [0.8.0] - 2026-11-07

### Added

- Counter-Strike 2 game server support (native 64-bit SRCDS, anonymous SteamCMD)
- verify-gameserver readiness gate (boot a game server and confirm it binds a port)


## [0.7.0] - 2026-11-07

### Added

- Icarus game server support (Windows dedicated server under Wine)


## [0.6.3] - 2026-09-07

### Added

- Run Enshrouded game server under GE-Proton
- Enshrouded game server support
- Minecraft game server support
- Necesse game server support
- Humanitz game server support
- VEIN game server
- Starbound game server with improved config
- The Forest game server
- Enhanced game server backup and configuration management
- Ofelia integration for script execution and logging
- GPL v3 LICENSE

### Changed

- Improved game update process
- Refactored Dockerfile and scripts for Ofelia integration
- Refactored script execution and logging across multiple files
- Improved startup script directory handling
- Improved Palworld documentation
- Refined README content and expanded project roadmap

### Removed

- Unused backup and restore scripts

### Fixed

- Enshrouded wine proton execution to run directly instead of through proton run
- Docker image publication to correct justmiles/bipops image name
- VEIN game cert mismatch
- Vein ability to run without password
- Aska startup slot

## [0.6.2] - 2026-09-06

### Changed

- Enshrouded now runs under GE-Proton instead of Wine


## [0.6.1] - 2026-09-02

### Added

- Support for enshrouded

### Fixed

- Publish to correct justmiles/bipops image name


## [0.6.0] - 2026-04-26

### Added

- Support for Minecraft and Necesse


## [0.5.1] - 2026-04-15

### Added

- Support for Starbound game server
- Support for VEIN game server
- Support for Aska game server
- Support for The Forest game server
- Game server backup and configuration management
- Humanitz integration

### Changed

- Improved Starbound configuration with missing server config items
- Enhanced game update process
- Improved Palworld documentation
- Refactored Dockerfile and scripts for Ofelia integration
- Reorganized game data storage and backup functionality
- Refactored file permissions and user management

### Removed

- Unused backup and restore scripts

### Fixed

- VEIN game certificate mismatch
- Aska startup slot issue
- Allow Vein to run without password


## [0.5.0] - 2026-04-15

### Added

- Add humanize functionality


## [0.4.0] - 2026-01-08

### Added

- Initial Starrupture support

### Changed

- Build process improvements


## [0.3.0] - 2025-12-30

### Added

- Starbound server support
- Starbound server configuration items

### Changed

- Starbound configuration handling


## [0.2.2] - 2025-11-25

### Fixed

- Allow vein to run without password


## [0.2.1] - 2025-11-21

### Fixed

- VEIN game cert mismatch


## [0.2.0] - 2025-11-21

### Added

- New game server VEIN

### Changed

- Improved game update process


## [0.1.0] - 2025-11-11

### Fixed

- Fixed Aska startup slot issue


## [0.0.6] - 2025-11-11

### Added

- Initial Aska gameserver support

### Changed

- Refined README content and expanded project roadmap


## [0.0.5] - 2025-10-14

### Added

- Support for The Forest game

### Removed

- Unused backup references


## [0.0.4] - 2025-10-02

_No user-facing changes were detected in the commits for this release._


## [0.0.3] - 2025-10-02

### Added

- Game server backup and configuration management enhancements

### Changed

- Script execution and logging refactored across multiple files
- Dockerfile and scripts refactored for Ofelia integration

### Removed

- Unused backup and restore scripts


## [0.0.2] - 2025-09-18

### Added

- File permission and user management system for bip-ops user
- Support for Palworld game configuration and management
- Support for Sons of the Forest game with launch functionality
- Unified .bip-ops.yaml configuration file replacing .gomplate
- Timestamp handling and enhanced backup strategy
- Standardized directory paths for volume mounts
- Game data storage and backup functionality

### Changed

- File paths and settings across scripts
- Project configuration and settings structure
- Dockerfile and configuration paths for consistency
- File interactions for increased efficiency
- Game start and backup processes

### Removed

- .gomplate configuration in favor of unified .bip-ops.yaml

### Fixed

- Sons of the Forest launch functionality
- Game startup and backup operations

