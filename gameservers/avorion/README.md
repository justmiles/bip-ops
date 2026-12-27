# Avorion

Avorion dedicated server. Steam app 565060, anonymous SteamCMD, native 64-bit Linux (~190 MB,
server 2.6). The issue tracker called it 32-bit; `bin/AvorionServer` is a 64-bit ELF and needs no
extra libraries. The client game is app 445220.

## Run

```sh
docker run -d --name avorion \
  -e BIPOPS_GAMESERVER=avorion \
  -e S6_KILL_GRACETIME=10000 \
  -e AVORION_SERVER_NAME="My Avorion Server" \
  -e AVORION_PASSWORD=secret \
  -e AVORION_ADMINS=76561197960287930 \
  -p 27000:27000/tcp -p 27000:27000/udp -p 27003:27003/udp -p 27020:27020/udp \
  -v avorion-game:/game -v avorion-backups:/backups \
  justmiles/bipops
```

## Ports

| Port              | Variable                     | Purpose |
| ----------------- | ---------------------------- | ------- |
| 27000/tcp+udp     | `AVORION_PORT`               | Game port, advertised in the server list. With Steam networking (always on here) nothing binds it: game traffic runs over the Steam query socket. It is only used by the deprecated TCP/UDP fallback when Steam is unreachable |
| 27003/udp         | `AVORION_QUERY_PORT`         | Avorion's own query port |
| 27020/udp         | `AVORION_STEAM_QUERY_PORT`   | Steam query (A2S) and Steam networking game traffic |
| 27021             | `AVORION_STEAM_MASTER_PORT`  | Passed to Steam, binds nothing (no need to publish it) |

None of the ports follow `AVORION_PORT`: each is its own flag, so two servers on one host need
four distinct values. Publish every port with the same number outside and inside, since Steam
advertises the numbers the server was given.

**Joining.** The server is always listed (`isListed=true`): players find it by name in the
in-game server browser. The server warns that with a query port other than 27003 "Players won't
find this server in the 'Join via IP' and 'Join LAN' windows", only through the server browser.
On a shared host only one server can have 27003, so use the browser. A password keeps a listed
server private.

## Settings

The galaxy and its `server.ini` live in `/game/avorion-data/galaxy`. The server writes all its
settings back to `server.ini` when it stops, so `start.sh` merges the managed keys into that file
before every start and leaves every other key as the server or an admin left it. Passwords are
never put on the command line.

| Variable                     | Default                  | Applies | Description |
| ---------------------------- | ------------------------ | ------- | ----------- |
| `AVORION_SERVER_NAME`        | `BipOps Avorion Server`  | every start | Name in the server list |
| `AVORION_DESCRIPTION`        | _(empty)_                | every start | Server description |
| `AVORION_PASSWORD`           | _(empty)_                | every start | Join password (the log shows only `password: yes`) |
| `AVORION_MAX_PLAYERS`        | `10`                     | every start | Player limit (1-64) |
| `AVORION_ADMINS`             | _(empty)_                | every start | SteamID64s, comma or space separated; several work. Added with `--admin`, so admins added in game (`/admin -a`) are kept in `admin.xml` |
| `AVORION_GAME_MODE`          | `normal`                 | new galaxy only | `normal` or `creative` (infinite resources). The server says changing the scenario later "can lead to broken saves" |
| `AVORION_SEED`               | _(random)_               | new galaxy only | Galaxy seed, letters and digits. Never written into an existing galaxy |
| `AVORION_DIFFICULTY`         | `0`                      | every start | -3 Beginner, -2 Easy, -1 Normal, 0 Veteran, 1 Expert, 2 Hardcore, 3 Insane. Hardcore and Insane also make ship loss permanent (no reconstruction) |
| `AVORION_COLLISION_DAMAGE`   | `1`                      | every start | Collision damage, 0 (off) to 1 (full) |
| `AVORION_PVP_DAMAGE`         | `true`                   | every start | Players can damage each other |
| `AVORION_SAME_START_SECTOR`  | `true`                   | every start | All new players start in the same sector |
| `AVORION_SAVE_INTERVAL`      | `300`                    | every start | Autosave interval in seconds (60-3600) |

Always set by `start.sh`: listed, Steam networking on (`useSteam`, the server calls the TCP
fallback "deprecated and potentially UNSAFE"), `workerThreads` = the container's CPU limit (the
default is the host's core count), the server's own hourly backups and stats CSV off (rsnapshot
backs up the galaxy), and the remote console off.

What was checked on 2.6.0.44650 and left out:

- **Infinite resources** on its own: the server resets `InfiniteResources` to false outside the
  Creative scenario. Use `AVORION_GAME_MODE=creative`.
- **Hardcore** as a switch: `HardcoreEnabled` and `PermaDestruction` are set by the server from the
  difficulty (2 and 3) and reset otherwise, whatever the file says.
- **Pausing** (`pausable`): could not be shown to do anything without a client.
- **Remote console**: plain-text TCP with no port exposed by BipOps; `rconPassword` is kept empty,
  which disables it.
- **Workshop mods** (`modconfig.lua` in the galaxy): not offered.

## Stop and save

SIGTERM makes the server save everything and exit cleanly ("Server is shutting down." ...
"Server shutdown successful."). s6 sends it on container stop; `start.sh` also forwards it. The
save took under 1 s on an empty galaxy and 2 s with 36 sectors loaded, so `S6_KILL_GRACETIME=10000`
leaves room for a grown galaxy. The output filter ignores TERM so the shutdown lines reach the log.

## Console and player count

The player count comes from A2S on the Steam query port (svc-metrics `strategy: a2s`). The server
is always listed, and a listed server answers A2S with its name, the seed as the map, players/max
and the game port; an unlisted one does not answer at all.

`start.sh` feeds the server's console from a FIFO (`/tmp/avorion-console`) so admins and tests can
send commands: `docker exec -u bipops <ctr> sh -c 'echo /status > /tmp/avorion-console'`.
`/run <lua>` runs Lua on the server (`Server().maxPlayers`, `GameSettings().permaDestruction`,
`Galaxy():loadSector(x, y)`). Two lines written back to back are merged into one garbled command,
and a line of about 230 characters or more makes the server stop reading its console until the
next start (it writes `input closed.` to the galaxy's serverlog only). 100 and 180 characters
worked. That is why the player count is not polled over the console.

## Resources

Measured with `--cpus 4 --memory 8g`: about 200 MB idle (empty galaxy), about 0.9 GB with 36
sectors loaded through `Galaxy():loadSector` (each player keeps their sector plus
`aliveSectorsPerPlayer` = 5 more in memory). Real players add ships, fights and trading on top.
