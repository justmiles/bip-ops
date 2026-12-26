# ARK: Survival Evolved

ARK: Survival Evolved dedicated server (the 2015 game, not ARK: Survival Ascended). Steam app
376030, anonymous SteamCMD, native Linux x86-64 (the binaries are 64-bit), about 22 GB installed
with every official map. The game itself is app 346110. Setup reference:
<https://ark.wiki.gg/wiki/Dedicated_server_setup>

## Run

```sh
docker run -d --name ark \
  -e BIPOPS_GAMESERVER=arksurvivalevolved \
  -e S6_KILL_GRACETIME=10000 \
  -e ARK_SESSION_NAME="My ARK Server" \
  -e ARK_SERVER_PASSWORD=secret \
  -e ARK_ADMIN_PASSWORD=admin-secret \
  -e ARK_MAP=TheIsland \
  -p 7777:7777/udp -p 7778:7778/udp -p 27015:27015/udp \
  -v ark-game:/game -v ark-backups:/backups \
  justmiles/bipops
```

Publish the ports with the same numbers outside and inside: the server advertises them to the
Steam server list.

## Ports

| Port      | Variable         | Purpose                                                        |
| --------- | ---------------- | -------------------------------------------------------------- |
| 7777/udp  | `ARK_PORT`       | Game; players join here                                        |
| 7778/udp  | _(none)_         | Raw UDP socket, always `ARK_PORT` + 1                          |
| 27015/udp | `ARK_QUERY_PORT` | Steam query (A2S, used for the player count and readiness)     |
| 27020/tcp | `ARK_RCON_PORT`  | RCON (admin password login). Do not publish it.                |

## Settings

`start.sh` merges these into `ShooterGame/Saved/Config/LinuxServer/GameUserSettings.ini` on every
start. The server rewrites that file when it stops and keeps keys it does not manage, so other
settings can be edited in the file directly (stop the server first). `Game.ini` in the same
folder is not touched.

| Variable                 | Default             | Description                                                                                                           |
| ------------------------ | ------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `ARK_SESSION_NAME`       | `BipOps ARK Server` | Name in the server list                                                                                                |
| `ARK_SERVER_PASSWORD`    | _(empty)_           | Join password (blank = none)                                                                                           |
| `ARK_ADMIN_PASSWORD`     | _(generated)_       | Admin password for `enablecheats <password>` in game and the RCON login. Blank: a random one is kept in `/game/.ark-admin-password`. |
| `ARK_MAP`                | `TheIsland`         | `TheIsland`, `TheCenter`, `ScorchedEarth_P`, `Ragnarok`, `Aberration_P`, `Extinction`, `Valguero_P`, `Genesis`, `CrystalIsles`, `Gen2`, `LostIsland` or `Fjordur`. Each map has its own world (`SavedArks/<map>.ark`); switching back returns to the old one. |
| `ARK_MAX_PLAYERS`        | `10`                | Player slots (1-255)                                                                                                  |
| `ARK_PVE`                | `false`             | `true` turns off player-versus-player damage (`ServerPVE`)                                                             |
| `ARK_DIFFICULTY`         | `5.0`               | `OverrideOfficialDifficulty`; the highest wild creature level is 30 times this value (5.0 = 150, as on official servers) |
| `ARK_XP_MULTIPLIER`      | `1.0`               | `XPMultiplier`                                                                                                        |
| `ARK_TAMING_MULTIPLIER`  | `1.0`               | `TamingSpeedMultiplier`                                                                                               |
| `ARK_HARVEST_MULTIPLIER` | `1.0`               | `HarvestAmountMultiplier`                                                                                             |
| `ARK_BATTLEYE`           | `true`              | `false` adds `-NoBattlEye`                                                                                            |
| `ARK_EXTRA_ARGS`         | _(empty)_           | Extra command-line flags                                                                                              |

Passwords go only into the INI: the server writes its full command line to the log
(`Commandline: ...`). `start.sh` also masks any `...Password=` value in the log.

## Memory and maps

Idle memory after boot, measured on an empty world (JUST-76), in GB: The Island 5.7, The Center
5.3, Scorched Earth 5.0, Ragnarok 6.2, Aberration 5.4, Extinction 5.0, Valguero 5.7, Fjordur 6.3,
Genesis 7.2, Crystal Isles 7.3, Lost Island 8.1, Genesis Part 2 12.5. Add 50-150 MB per player.
`start.sh` reads the container's memory limit (cgroup) and, when the chosen map needs more than
that (the table in `start.sh`, idle plus about 2.5 GB), hosts The Island instead and logs why.
With a 12 GB limit every map except `Gen2` fits.

Startup takes 1.5-2.5 minutes for The Island and up to about 5 minutes for the large maps once
the files are installed. The ready line is `Full Startup: N seconds`.

## Data and backups

The backup dir is `ShooterGame/Saved`: `SavedArks/` (worlds, players `.arkprofile`, tribes
`.arktribe`) and `Config/LinuxServer/` (settings). `Logs/` is excluded from snapshots.

## Notes

- **Saving on stop:** the server saves the world on SIGTERM or SIGINT (`Saving world...` /
  `World Save Complete. Took 0.9`) and then crashes in teardown (SIGSEGV or SIGABRT), which
  `start.sh` treats as a normal stop. `ulimit -c 0` keeps it from writing core files. A fresh
  world saves in about 1 second; set `S6_KILL_GRACETIME=10000` so a large built-up world has time
  to finish. The server also autosaves every 15 minutes (`AutoSavePeriodMinutes`).
- The next start loads the same world; it first copies it to `<map>_NewLaunchBackup.bak`.
- Without `-FORCELOGFLUSH` the server writes `ShooterGame.log` only when it exits, and its
  stdout has almost nothing. `start.sh` passes the flag and follows the log file.
- Player count: A2S on the query port (`Players: N/max`). The server answers A2S once it is up.
- Not supported in this version: Epic Games Store crossplay (`-crossplay` needs
  `-PublicIPForEpic=<public address>`, which the container does not know) and mods
  (`GameModIds` / `-automanagedmods`).
- The wiki raises the open files limit to 100000; the container already has 65535 or more, and
  the server ran without file errors.
