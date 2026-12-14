# Terraria

This directory contains the configuration and scripts for running a vanilla Terraria dedicated server using BipOps.

The server is the official Linux build published on terraria.org. It needs no Steam account: the
Steam copy (app 105600) only downloads for an account that owns the game, so `install.sh` fetches
the free zip instead and records the installed version in `/game/.terraria_version`.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=terraria \
  -e TERRARIA_WORLD_NAME=MyWorld \
  -e TERRARIA_MAX_PLAYERS=8 \
  -p 7777:7777/tcp \
  -v /path/to/game:/game \
  -v /path/to/backups:/backups \
  justmiles/bipops
```

Players join with Multiplayer > Join via IP, using the host address and port 7777.

## Required Ports

| Port | Protocol | Description     |
| ---- | -------- | --------------- |
| 7777 | TCP      | Game connection |

## Volume Mounts

| Host Path        | Container Path | Description            |
| ---------------- | -------------- | ---------------------- |
| /path/to/game    | /game          | Game files directory   |
| /path/to/backups | /backups       | Backup files directory |

## Environment Variables

### Install

| Variable           | Default  | Description                                                                         |
| ------------------ | -------- | ----------------------------------------------------------------------------------- |
| `TERRARIA_VERSION` | `latest` | Server file number on terraria.org (e.g. `1462` for 1.4.6.2). `latest` asks the API. |

### Server Configuration (serverconfig.txt)

| Variable                    | Default                                | Description                                                                   |
| --------------------------- | -------------------------------------- | ----------------------------------------------------------------------------- |
| `TERRARIA_WORLD_NAME`       | `BipOps`                               | World name. Loads `/game/worlds/<name>.wld`, creating it if missing.          |
| `TERRARIA_WORLD_SIZE`       | `2`                                    | Size used when the world is created: `1` small, `2` medium, `3` large.        |
| `TERRARIA_DIFFICULTY`       | `0`                                    | Difficulty used when the world is created: `0` classic, `1` expert, `2` master, `3` journey. |
| `TERRARIA_SEED`             | _(empty)_                              | Seed used when the world is created (random if empty).                        |
| `TERRARIA_MAX_PLAYERS`      | `8`                                    | Maximum number of players (1-255).                                            |
| `TERRARIA_PORT`             | `7777`                                 | TCP port the server listens on.                                               |
| `TERRARIA_PASSWORD`         | _(empty)_                              | Server password. Empty means no password.                                     |
| `TERRARIA_MOTD`             | `Welcome to a BipOps Terraria server!` | Message of the day.                                                           |
| `TERRARIA_SECURE`           | `1`                                    | Built-in cheat protection (`1` on, `0` off).                                  |
| `TERRARIA_LANGUAGE`         | `en-US`                                | Server language. Keep `en-US`: player tracking matches the English log lines. |
| `TERRARIA_NPC_STREAM`       | `60`                                   | NPC stream rate; lower reduces enemy skipping at the cost of bandwidth.        |
| `TERRARIA_WORLD_ROLLBACKS`  | `2`                                    | Number of world rollback backups the game keeps next to the world file.       |

### Runtime

| Variable                    | Default | Description                                                  |
| --------------------------- | ------- | ------------------------------------------------------------ |
| `TERRARIA_AUTOSAVE_MINUTES` | `10`    | Send `save` to the server console this often. `0` disables.  |

## Notes

- World settings (size, difficulty, seed) only apply when the world is first created.
- Worlds, rollbacks and the ban list live in `/game/worlds`, which rsnapshot backs up.
- The server console is fed from a FIFO. `start.sh` sends `save` on the autosave interval and
  `exit` (which saves) when the container stops.
- Player tracking tails the console for `<name> has joined.` / `<name> has left.`.
- This is vanilla Terraria; TShock and tModLoader are not included.
