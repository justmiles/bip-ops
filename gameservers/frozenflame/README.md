# Frozen Flame Server

Native Linux dedicated server for Frozen Flame (Unreal Engine 4), installed with
anonymous SteamCMD (app `1348640`). Developer docs:
<https://github.com/DreamsideInteractive/FrozenFlameServer>.

## Quickstart

```bash
docker run --rm -it --name bip-ops \
  -e BIPOPS_GAMESERVER=frozenflame \
  -e FROZENFLAME_SERVER_NAME="BipOps Frozen Flame Server" \
  -e FROZENFLAME_RCON_PASSWORD=change-me \
  -p 7777:7777/udp \
  -p 25575:25575/udp \
  -v /path/to/frozenflame/game:/game \
  -v /path/to/frozenflame/backups:/backups \
  justmiles/bipops
```

## Ports

| Port  | Protocol | Variable                | Description                         |
| ----- | -------- | ----------------------- | ----------------------------------- |
| 7777  | UDP      | `FROZENFLAME_PORT`       | Game traffic (clients connect here) |
| 25575 | UDP      | `FROZENFLAME_QUERY_PORT` | Steam query                         |
| 27015 | TCP      | `FROZENFLAME_RCON_PORT`  | RCON (keep private)                 |

The query and RCON ports are the reverse of the usual Source defaults, so both are always passed explicitly.

## Environment Variables

### Server

| Variable                      | Default                      | Description                                                                                 |
| ----------------------------- | ---------------------------- | ------------------------------------------------------------------------------------------- |
| `FROZENFLAME_SERVER_NAME`     | `BipOps Frozen Flame Server` | Server name (`-MetaGameServerName`)                                                          |
| `FROZENFLAME_SERVER_PASSWORD` | _(empty)_                    | Join password                                                                               |
| `FROZENFLAME_MAX_PLAYERS`     | `10`                         | Maximum players                                                                             |
| `FROZENFLAME_GAME_MODE`       | `campaign`                   | `campaign` (Heaven map) or `cataclysm` (Survive map)                                        |
| `FROZENFLAME_PUBLIC`          | `false`                      | `true` adds the developer's MetaServer block to Engine.ini (public list, see notes)         |
| `FROZENFLAME_RCON_PASSWORD`   | `bipops`                     | RCON password. Set your own. Log in as `admin:<password>`                                    |
| `FROZENFLAME_NO_EAC`          | `false`                      | `true` passes `-noeac`; players must then start the game without EasyAntiCheat              |
| `FROZENFLAME_EXTRA_ARGS`      | _(empty)_                    | Extra command line arguments                                                                |

### Game balance (`Game.ini`, `[/Script/FrozenFlame.GameBalance]`)

| Variable                                    | Default | Setting                               |
| ------------------------------------------- | ------- | ------------------------------------- |
| `FROZENFLAME_PVP`                           | `True`  | `bFreePVP` (PvP between non-friends)  |
| `FROZENFLAME_DAY_DURATION`                  | `3600`  | `DurationOfDay` (seconds)             |
| `FROZENFLAME_HEALTH_AFTER_RESPAWN`          | `0.5`   | `HealthRateAfterRespawn`              |
| `FROZENFLAME_RESTORE_HEALTH_ON_LEVEL_UP`    | `True`  | `bRestoreHealthOnLevelUp`             |
| `FROZENFLAME_JUMP_STAMINA_COST`             | `6`     | `JumpStaminaCost`                     |
| `FROZENFLAME_SPRINT_STAMINA_COST`           | `1`     | `SprintStaminaCost`                   |
| `FROZENFLAME_ARMOR_DURABILITY_LOSS_ON_DEATH`| `25`    | `ArmorDurabilityReducementAfterDeath` |
| `FROZENFLAME_WEAPON_DURABILITY_COST`        | `0.5`   | `DefaultWeaponDurabilityCost`         |
| `FROZENFLAME_MIN_LEVEL_TO_DROP_ITEMS`       | `0`     | `MinimalLevelToDropItemAfterDeath`    |
| `FROZENFLAME_DROP_EQUIPPED_ITEMS`           | `False` | `bDropEquippedItems`                  |
| `FROZENFLAME_DROP_EQUIPABLE_ITEMS`          | `False` | `bDropEquipableItems`                 |
| `FROZENFLAME_DROP_FOOD_ITEMS`               | `False` | `bDropFoodItems`                      |
| `FROZENFLAME_LEVEL_UP_FLAME_RATE`           | `1`     | `LevelUpFlameRate`                    |
| `FROZENFLAME_MONSTER_HEALTH_MULTIPLIER`     | `1`     | `MonstersHealthMultiplier`            |
| `FROZENFLAME_MONSTER_DAMAGE_MULTIPLIER`     | `1`     | `MonstersDamageMultiplier`            |
| `FROZENFLAME_FREE_BUILDING`                 | `False` | `bNoModuleCost`                       |
| `FROZENFLAME_INVULNERABLE_BUILDINGS`        | `False` | `bInvulnerableModules` (no decay)     |
| `FROZENFLAME_DECAY_THRESHOLD`               | `0`     | `DecayThreshold`                      |
| `FROZENFLAME_CREATURES_DAMAGE_BUILDINGS`    | `False` | `bAllowCreaturesToDamageBuildings`    |
| `FROZENFLAME_PLAYERS_DAMAGE_BUILDINGS`      | `True`  | `bAllowPlayersToDamageBuildings`      |

## Saves, stop and backups

- The world is in `/game/FrozenFlame/Saved/SaveGames` (`WorldSave.sav`, `WorldGeneration.sav`, ...). It is the backup directory.
- The server does **not** save on SIGTERM, and Unreal replaces an inherited "ignore" handler. `start.sh`
  starts it with SIGTERM/SIGINT *blocked* (via perl `sigprocmask`), and on stop runs
  `svc-metrics rcon Admin_SaveAll` then `Admin_Shutdown`. The save takes under a second, the exit about 8 seconds.
- The server rewrites `Engine.ini` on exit. `configure-game` renders it again on every start.

## Metrics

`strategy: rcon`, `Admin_GetOnlinePlayers`, which replies `N players online`. The count comes from
`count_regex`, and the login uses `password_prefix: "admin:"`. Ready is the log line
`LogFFNet: Rcon Server ON` (the password in that line is masked in the log).

## Notes

- EasyAntiCheat: the server runs EOS anti-cheat. A healthy start logs `LogEOSAnalytics: Start Session`.
  Players drop after 20-30 seconds when the server and client EAC state differ.
- `FROZENFLAME_PUBLIC`: as of 2026-12, `meta.frozen-flame.xyz` does not resolve, so the public list
  registration fails. The server sends heartbeats there even with `FROZENFLAME_PUBLIC=false`, so expect
  harmless `Couldn't resolve host name` warnings. Players join by IP:port.
- Steam initialises the game server API with AppId 715400 (the game), and the query port binds, but it
  does not answer A2S_INFO (tested 2026-12-24). The game lists servers through its own MetaServer, not the
  Steam server browser, so the platform does not need to mirror the query port.
- Measured on an idle Campaign world: about 4.2 GiB RSS and 0.4-0.8 vCPU (tick rate drops to 5 when empty).
