#!/usr/bin/env python3
"""Hypersomnia settings for BipOps.

Usage: hypersomnia-config.py write <user dir> <port>

Reads the BipOps settings (HYPERSOMNIA_* environment variables, set by the platform) and writes
them as JSON with a real encoder, so no value can add or change another setting:

  <user dir>/conf.d/bipops.json   the server's settings (server_start, server, instances,
                                  self_update), rewritten at every start
  <user dir>/conf.d/private.json  server_private: the password and the admins (mode 600)

start.sh runs the game with every HYPERSOMNIA_* variable removed from its environment, so only
these files (and runtime_prefs.json) configure it.

runtime_prefs.json holds what the server changed while it ran. The game writes its whole effective
"server" section there (what differs from the defaults and conf.d) at start, on a change from the
administration panel and at quit, and on the next start the file wins over conf.d. Admins here
only get limited rights (RCON): the map, the game mode and the map cycle. So at every start the
file is cut down to those keys and:

- a key whose BipOps setting changed since the last start is dropped: the site's change wins;
- otherwise the admin's change is kept: the panel's change wins until the setting is changed on
  the site (the latest change wins);
- every other key is dropped: only the site sets them;
- maps that are not official Hypersomnia arenas are dropped from the kept map and map cycle.

The settings applied at the last start are kept in <user dir>/.bipops-applied.json.
"""

import json
import os
import re
import sys

OFFICIAL_ARENAS = ["de_cyberaqua", "de_silo", "fy_minilab"]
GAME_MODES = ["bomb_defusal", "gun_game"]
MAX_SLOTS = 58
BOT_DIFFICULTIES = ["VERY_EASY", "EASY", "MEDIUM", "HARD", "PROGRESSIVE"]
ACCOUNT_RE = re.compile(r"^(steam_[0-9]{1,20}|0x[0-9a-fA-F]{8,128}|key_[0-9a-fA-F]{64})$")


def warn(msg):
    print("[bipops] WARNING: " + msg, flush=True)


def env(name, default=""):
    return os.environ.get(name, default)


def clean_text(value, limit):
    # Printable text on one line: no control characters (the log and the server list show it).
    value = "".join(ch for ch in value if ch.isprintable())
    return value.strip()[:limit]


def as_bool(name, default):
    v = env(name, "").strip().lower()
    if v in ("true", "1", "on", "yes"):
        return True
    if v in ("false", "0", "off", "no"):
        return False
    if v:
        warn("%s=%r is not true or false; using %s." % (name, v, str(default).lower()))
    return default


def as_int(name, default, lo, hi):
    v = env(name, "").strip()
    if not v:
        return default
    if not re.fullmatch(r"[0-9]{1,6}", v) or not lo <= int(v) <= hi:
        warn("%s=%r is not a number from %d to %d; using %s." % (name, v, lo, hi, default))
        return default
    return int(v)


def as_speed(name, default):
    v = env(name, "").strip()
    if not v:
        return default
    try:
        f = round(float(v), 2)
    except ValueError:
        f = -1
    if not re.fullmatch(r"[0-9](\.[0-9]{1,2})?", v) or not 0.5 <= f <= 1.5:
        warn("%s=%r is not a speed from 0.5 to 1.5; using %s." % (name, v, default))
        return default
    return f


def arena_entry(text):
    """'de_silo' or 'de_silo gun_game' with an official arena and a known mode, or None."""
    words = text.split()
    if not words or len(words) > 2 or words[0] not in OFFICIAL_ARENAS:
        return None
    if len(words) == 2 and words[1] not in GAME_MODES:
        return None
    return " ".join(words)


def settings():
    """The BipOps settings, checked: (server section, server_private section, slots, port)."""
    name = clean_text(env("HYPERSOMNIA_SERVER_NAME", "BipOps Hypersomnia Server"), 60)
    if not name:
        name = "BipOps Hypersomnia Server"

    cycle = []
    for item in re.split(r"[,\n]", env("HYPERSOMNIA_MAP_CYCLE", "")):
        item = item.strip()
        if not item:
            continue
        entry = arena_entry(item)
        if entry is None:
            warn("map cycle: %r is not an official arena (%s); left out." % (item[:40], ", ".join(OFFICIAL_ARENAS)))
        elif entry not in cycle:
            cycle.append(entry)
    if not cycle:
        cycle = list(OFFICIAL_ARENAS)

    start_map = env("HYPERSOMNIA_MAP", "").strip()
    if start_map and start_map not in [c.split()[0] for c in cycle]:
        warn("start map %r is not in the map cycle; the cycle chooses." % start_map[:40])
        start_map = ""

    bot_quota = []
    quota = env("HYPERSOMNIA_BOT_QUOTA", "").strip().lower()
    if quota not in ("", "map", "default"):
        n = as_int("HYPERSOMNIA_BOT_QUOTA", None, 0, 20)
        if n is not None:
            bot_quota = [n]

    difficulty = env("HYPERSOMNIA_BOT_DIFFICULTY", "PROGRESSIVE").strip().upper() or "PROGRESSIVE"
    if difficulty not in BOT_DIFFICULTIES:
        warn("bot difficulty %r is not one of %s; using PROGRESSIVE." % (difficulty[:20], ", ".join(BOT_DIFFICULTIES)))
        difficulty = "PROGRESSIVE"

    admins = []
    for item in re.split(r"[,\s]+", env("HYPERSOMNIA_ADMINS", "")):
        if not item:
            continue
        if not ACCOUNT_RE.fullmatch(item):
            warn("admins: %r is not an account id (steam_..., 0x... or key_...); left out." % item[:40])
            continue
        if item.startswith("0x"):
            item = "0x" + item[2:].lower()
        if item not in [a["account"] for a in admins]:
            # Limited rights only: kick, ban, the arena, the game mode and the map cycle.
            admins.append({"account": item, "rcon": "RCON"})

    password = env("HYPERSOMNIA_PASSWORD", "")
    password = "".join(ch for ch in password if ch.isprintable())[:64]

    server = {
        "server_name": name,
        "map": start_map,
        "game_mode": "",
        "map_cycle": cycle,
        "map_cycle_random": as_bool("HYPERSOMNIA_MAP_CYCLE_RANDOM", True),
        "map_cycle_game_mode_always": "",
        "map_cycle_add_custom_maps": False,
        "bots": True,
        "bot_quota": bot_quota,
        "bot_difficulty": difficulty,
        "friendly_fire": as_bool("HYPERSOMNIA_FRIENDLY_FIRE", False),
        "game_speed": as_speed("HYPERSOMNIA_GAME_SPEED", 0.75),
        # Not offered: the server stays off the public list and out of the browser (see README).
        "notified_server_list": "",
        "allow_webrtc_clients": False,
        # No community maps: only the official arenas that ship with the server.
        "external_arena_files_provider": "",
        "sync_all_external_arenas_on_startup": False,
        # Updates happen at start (install.sh), never under players.
        "daily_autoupdate": False,
        "suppress_new_community_server_webhook": True,
    }
    private = {
        "server_password": password,
        "admin_profiles": admins,
        "allowed_accounts": [],
        "spectator_account": "",
        "discord_webhook_url": "",
        "telegram_webhook_url": "",
        "telegram_alerts_webhook_url": "",
        "report_ranked_match_url": "",
        "report_ranked_match_aux_endpoints": [],
        "tournament_results_webhook_url": "",
    }
    slots = as_int("HYPERSOMNIA_SLOTS", 16, 1, MAX_SLOTS)
    port = as_int("HYPERSOMNIA_PORT", 8412, 1, 65535)
    return server, private, slots, port


def strip_json_comments(text):
    """JSON with // and /* */ comments (as the game writes them) to plain JSON."""
    out = []
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            while j < n and text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def write_json(path, data, mode=0o644):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "w") as f:
        json.dump(data, f, indent=4, ensure_ascii=True)
        f.write("\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def read_json(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            data = json.loads(strip_json_comments(f.read()) or "{}")
        return data if isinstance(data, dict) else {}
    except FileNotFoundError:
        return {}
    except ValueError:
        warn("%s could not be read; starting it anew." % os.path.basename(path))
        return {}


# What an admin with limited rights can change, and the BipOps setting each one follows.
ADMIN_KEYS = {
    "map": "map",
    "game_mode": "map",
    "map_cycle": "map_cycle",
    "map_cycle_random": "map_cycle",
    "map_cycle_game_mode_always": "map_cycle",
}


def reconcile_runtime_prefs(user, server):
    path = os.path.join(user, "runtime_prefs.json")
    applied_path = os.path.join(user, ".bipops-applied.json")
    applied = read_json(applied_path)
    site = {
        "map": [server["map"]],
        "map_cycle": [server["map_cycle"], server["map_cycle_random"]],
    }
    prefs = read_json(path)
    kept_server = {}
    old_server = prefs.get("server") if isinstance(prefs.get("server"), dict) else {}
    for key, value in old_server.items():
        setting = ADMIN_KEYS.get(key)
        if setting is None:
            continue
        if applied.get(setting) != site[setting]:
            print("[bipops] Settings: %s changed on the site; the panel's %s is replaced." % (setting, key), flush=True)
            continue
        if key == "map" and value and value not in OFFICIAL_ARENAS:
            continue
        if key == "map_cycle":
            if not isinstance(value, list):
                continue
            value = [e for e in (arena_entry(str(v)) for v in value) if e]
            if not value:
                continue
        if key in ("game_mode", "map_cycle_game_mode_always") and value and value not in GAME_MODES:
            continue
        kept_server[key] = value
    if kept_server:
        print("[bipops] Settings: kept from the administration panel: %s" % ", ".join(sorted(kept_server)), flush=True)
    write_json(path, {"server": kept_server} if kept_server else {}, 0o600)
    write_json(applied_path, site, 0o600)


def write(user, port_arg):
    server, private, slots, port = settings()
    if port_arg:
        port = int(port_arg)
    confd = os.path.join(user, "conf.d")
    os.makedirs(confd, exist_ok=True)
    # Only BipOps' own files configure the server.
    for name in os.listdir(confd):
        if name not in ("bipops.json", "private.json"):
            os.remove(os.path.join(confd, name))
    config = {
        "server_start": {"ip": "0.0.0.0", "port": port, "slots": slots},
        "server": server,
        "instances": {"casual": 0, "ranked": 0},
        "self_update": {
            # The game's own updater is never used: install.sh updates at start. A panel's
            # "check for updates" then reaches nothing.
            "update_on_launch": False,
            "update_host": "http://127.0.0.1:9",
            "update_path": "/none",
        },
    }
    write_json(os.path.join(confd, "bipops.json"), config)
    write_json(os.path.join(confd, "private.json"), {"server_private": private}, 0o600)
    reconcile_runtime_prefs(user, server)
    summary = "slots %d, maps %s%s, bots %s (%s), friendly fire %s, speed %s, password %s, admins %d" % (
        slots,
        ",".join(server["map_cycle"]),
        " (start " + server["map"] + ")" if server["map"] else "",
        server["bot_quota"][0] if server["bot_quota"] else "map default",
        server["bot_difficulty"],
        "on" if server["friendly_fire"] else "off",
        server["game_speed"],
        "set" if private["server_password"] else "none",
        len(private["admin_profiles"]),
    )
    print("[bipops] Settings: " + summary, flush=True)


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "write":
        write(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else "")
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
