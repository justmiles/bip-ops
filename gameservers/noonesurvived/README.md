# No One Survived

This directory contains the configuration and scripts for running a No One Survived dedicated
server using BipOps.

The server is the "No One Survived Dedicated Server" Steam tool (app 2329680, anonymous
SteamCMD; the game itself is app 1963370). It ships only as a Windows Unreal Engine 5 build
(`WRSH/Binaries/Win64/WRSHServer.exe`), so it runs under the distro Wine. It needs no X server
(`usex: false`) and none of the `vcrun2022`/`corefonts` winetricks the Pelican egg installs. The
install is about 12.9 GB plus a small Wine prefix in `/game/.wine`.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=noonesurvived \
  -e NOONESURVIVED_SERVER_NAME="My No One Survived Server" \
  -e NOONESURVIVED_PASSWORD=changeme \
  -e NOONESURVIVED_ADMIN_PASSWORD=changeme-too \
  -p 7777:7777/udp -p 27015:27015/udp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players join from **Multiplayer > Private Server** and search for the server name.

## Required Ports

| Port  | Protocol | Variable                   | Description                                         |
| ----- | -------- | -------------------------- | --------------------------------------------------- |
| 7777  | UDP      | `NOONESURVIVED_PORT`       | Game port (`-Port`, `[URL] Port`), Unreal IpNetDriver. |
| 27015 | UDP      | `NOONESURVIVED_QUERY_PORT` | Steam query port (`-QueryPort`), answers A2S.       |

The server listens on UDP only (checked 2026-12-24). It also opens TCP 1985 (Unreal's
"Display Control" trace listener); do not publish it. Both ports are advertised to Steam, so
publish them with the same external and internal numbers.

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

`start.sh` merges these into `WRSH/Saved/Config/WindowsServer/Game.ini` and `Engine.ini` on every
start. Other keys in those files are kept. The game rewrites `Game.ini` at boot and drops keys
whose value equals its built-in default, so a missing key there is normal.

| Variable                          | Default                          | INI key                                     | Description |
| --------------------------------- | -------------------------------- | ------------------------------------------- | ----------- |
| `NOONESURVIVED_SERVER_NAME`       | `BipOps No One Survived Server`  | `[ServerSetting] ServerName`                | Name in the server list. |
| `NOONESURVIVED_PASSWORD`          | _(empty)_                        | `Password`, `NeedPassword`                  | Join password. `NeedPassword` is set to `True` only when a password is given. |
| `NOONESURVIVED_ADMIN_PASSWORD`    | _(empty)_                        | `AdminPassword`                             | Password for the in-game admin panel (Alt+Shift+O). |
| `NOONESURVIVED_SAVE_NAME`         | `BipOps`                         | `SaveName`                                  | World save name; files are `<name>_<n>.sav`. Letters, digits and `-` only, at most 32. A new name starts a new world. |
| `NOONESURVIVED_MAX_PLAYERS`       | `8`                              | `MaxPlayers`                                | 1-50. |
| `NOONESURVIVED_ZOMBIE_SPAWN`      | `50`                             | `NumOfZombieSpawn`                          | Zombies per horde wave, 25-100. |
| `NOONESURVIVED_REGION`            | `All`                            | `Region`                                    | `All`, `AF`, `AS`, `EU`, `NA`, `OC` or `SA`. |
| `NOONESURVIVED_PVP`               | `False`                          | `[GameSettings] PVP`                        | Player versus player. |
| `NOONESURVIVED_DAY_LENGTH`        | `45`                             | `DayLength`                                 | Minutes per in-game day: 45, 90 or 120. |
| `NOONESURVIVED_ZOMBIE_ATTACK`     | `True`                           | `ZombieAttack`                              | Horde attacks on or off. |
| `NOONESURVIVED_ZOMBIE_ATTACK_DAY` | `7`                              | `ZombieAttackDay`                           | Days between horde attacks, 1-30. |
| `NOONESURVIVED_PORT`              | `7777`                           | `[URL] Port`                                | Game port. |
| `NOONESURVIVED_QUERY_PORT`        | `27015`                          | `[OnlineSubsystemSteam] GameServerQueryPort`| Steam query port. |
| `NOONESURVIVED_EXTRA_ARGS`        | _(empty)_                        |                                             | Extra launch options. |

`[OnlineSubsystemSteam] bUseSteamNetworking` is always `False`: the server does not start with it
on. `AutoUpdate` is forced to `False` (BipOps updates the files with SteamCMD at each start).
Other `[GameSettings]` keys documented by hosting providers (`ZombieNum`, `ZombieStreng`,
`PermanentDead`, `MaterialNum`, `ItemSpawn` and so on) can be edited in `Game.ini` by hand.

Values are written to an INI file, so `"`, `\`, `;` and `#` are removed from names and passwords.

## Saves and Backups

- Worlds: `WRSH/Saved/SaveGames/WorldSaves/<SaveName>_<n>.sav`, intermediate saves in
  `SaveGames/AutoSave/`, the ban list in `SaveGames/BlackList.json`.
- **No save on stop.** Under Wine the server exits within a second on SIGTERM or SIGINT, writes
  nothing and logs nothing, and it has no console or RCON to ask for a save. Progress since the
  last autosave is lost on a stop or restart.
- **An empty world is never saved.** With no player ever connected, nothing is written to
  `SaveGames` (watched for over 30 minutes, 2026-12-24). The autosave interval with players online
  is not documented; measure it in the first real-client test.
- Backups (`backupdir`) cover `/game/WRSH/Saved` (SaveGames and Config) and exclude `Logs/` and
  `Crashes/`.

## Logs

The shipped `Engine.ini` turns logging off (`[Core.Log] global = none`); `start.sh` removes that
section so the ready line, joins and errors reach the log. It sends stdout to `/dev/null`, follows
`Saved/Logs/WRSH.log`, and drops the boot-time flood of Blueprint `LogScript` warnings with their
call stacks (about 13,000 lines per boot) and verbose Steam sockets lines. Anything shaped like
`Password=` is masked. Passwords live only in `Game.ini` and never appear on the command line.

## Metrics

- Player count: Steam A2S on the query port (`strategy: a2s`); A2S reports players and max players.
- Ready: the log line `[HDCKGameInstance_C_...] ServerCreate`, about 90 seconds after start
  (installed files), or the first A2S reply.

## Resource Use (measured 2026-12-24, empty server)

The process RSS reads about 9.7 GB because Wine maps the 12 GB of `.pak` files; use the cgroup
figure instead. The cgroup charge was 3.6 GB right after boot and kept growing with nobody online
(about 5 GB anonymous memory after 10 minutes, peak 7.2 GB including the SteamCMD validate). Idle
CPU is about half of one core. Boot takes about 90 seconds after the files are installed.
