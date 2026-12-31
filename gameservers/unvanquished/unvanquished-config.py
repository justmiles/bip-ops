#!/usr/bin/env python3
# Writes the Unvanquished server settings for start.sh from the environment.
#
#   unvanquished-config.py <home dir> <args file>
#
# Writes <home>/config/server.cfg and the per-map configs <home>/config/map/*.cfg.
#
# server.cfg is run by the server as console commands (Daemon engine): a line break or ';'
# outside quotes ends a command, '//' starts a comment, and '$name$' is replaced with the value
# of a setting even inside quotes. Inside quotes '\"', '\\', '\$' and '\;' are escapes (checked
# on 0.56.2). So every free-text value has its control characters removed, is cut to a byte
# length on a UTF-8 boundary, gets '\', '"' and '$' escaped with a backslash and is put in
# quotes: it can never end its string, start another command or print another setting (such as
# the password).
#
# Map rotation: the game's own rotation file (maprotation.cfg) is read from the base package
# first, and the stock one there names Perseus and Yocto, so it fails to load on this server and
# a file in the home dir is never read. Instead the rotation is made with g_nextMap (the map
# the server loads after a match): the game runs config/map/default.cfg and then
# config/map/<map>.cfg from the home dir at every map load, and each one sets g_nextMap to the
# map after it in the rotation (a map voted in that is not in the rotation goes back to the
# first map). Only the eight installed maps are accepted, anywhere.
#
# The args file gets the numeric settings the engine needs before it starts (one argument per
# line, for -set on the command line). Prints one summary line without the password.
import os
import re
import sys

# The maps BipOps installs (install.sh MAPS). Chasm, Perseus and Yocto are not installed.
MAPS = ["plat23", "antares", "forlorn", "parpax", "spacetracks", "station15", "thunder", "vega"]


def text(name, default, max_bytes):
    value = os.environ.get(name)
    if value is None:
        value = default
    value = "".join(ch for ch in value if ch >= " " and ch != "\x7f")
    raw = value.encode("utf-8", "ignore")[:max_bytes]
    return raw.decode("utf-8", "ignore").strip()


def quote(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$") + '"'


def number(name, default, low, high):
    value = os.environ.get(name, "").strip()
    if re.fullmatch(r"-?[0-9]{1,6}", value) and low <= int(value) <= high:
        return int(value)
    if value:
        print("[bipops] WARNING: %s=%r is not a whole number from %d to %d; using %d." % (name, value, low, high, default))
    return default


def flag(name, default):
    value = os.environ.get(name, "").strip().lower()
    if value in ("true", "1", "yes", "on"):
        return True
    if value in ("false", "0", "no", "off"):
        return False
    if value:
        print("[bipops] WARNING: %s=%r is not true or false; using %s." % (name, value, str(default).lower()))
    return default


def maps(name, default):
    value = os.environ.get(name)
    if value is None or not value.strip():
        return list(default)
    out = []
    for m in re.split(r"[\s,]+", value.strip().lower()):
        if not m:
            continue
        if m not in MAPS:
            print("[bipops] WARNING: map %r in %s is not offered (maps: %s); left out." % (m[:40], name, ", ".join(MAPS)))
            continue
        if m not in out:
            out.append(m)
    return out or list(default)


def write(path, lines, mode=0o600):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def main():
    home, args_path = sys.argv[1:3]
    cfg_path = os.path.join(home, "config", "server.cfg")
    map_dir = os.path.join(home, "config", "map")
    os.makedirs(map_dir, exist_ok=True)

    port = number("UNVANQUISHED_PORT", 27960, 1, 65535)
    # The name goes into the server info string, where '\', ';' and '"' are not allowed (the
    # engine would refuse the whole name); '$' is dropped as well so no console ever expands it.
    name = text("UNVANQUISHED_SERVER_NAME", "BipOps Unvanquished Server", 100)
    name = name.replace('"', "'").replace(";", ",").replace("\\", "/").replace("$", "").strip()
    name = name or "BipOps Unvanquished Server"
    motd = text("UNVANQUISHED_MOTD", "Welcome! Have fun.", 400)
    password = text("UNVANQUISHED_PASSWORD", "", 64)
    max_players = number("UNVANQUISHED_MAX_PLAYERS", 16, 2, 24)
    time_limit = number("UNVANQUISHED_TIME_LIMIT", 45, 0, 180)
    bots = number("UNVANQUISHED_BOTS", 0, 0, 12)
    # Bots use player slots (sv_maxclients) and step aside one by one as players join a team. A
    # player needs a free slot to connect, so the bots of both teams together leave at least one.
    if 2 * bots > max_players - 1:
        print("[bipops] WARNING: %d bots per team would fill the %d player slots; using %d per team."
              % (bots, max_players, (max_players - 1) // 2))
        bots = (max_players - 1) // 2
    bot_skill = number("UNVANQUISHED_BOT_SKILL", 5, 1, 9)
    balance = flag("UNVANQUISHED_TEAM_BALANCE", True)
    rotation = maps("UNVANQUISHED_MAP_ROTATION", MAPS)
    start = os.environ.get("UNVANQUISHED_START_MAP", "").strip().lower()
    if start and start not in MAPS:
        print("[bipops] WARNING: start map %r is not offered (maps: %s); using %s." % (start[:40], ", ".join(MAPS), rotation[0]))
        start = ""
    start = start or rotation[0]

    lines = [
        "// Written by BipOps at every start from the server's settings. Changes here are lost.",
        "set sv_hostname " + quote(name),
        "set g_motd " + quote(motd),
        "set g_password " + quote(password),
        "set timelimit %d" % time_limit,
        "set g_bot_defaultFill %d" % bots,
        "set g_bot_defaultSkill %d" % bot_skill,
        # 1 = a player cannot join the team that already has more players (bots not counted).
        "set g_teamForceBalance %d" % (1 if balance else 0),
        # Players join by address with the 0.56.2 client, which already has every package: no
        # downloads from this server or from dl.unvanquished.net.
        "set sv_allowDownload 0",
        "set sv_wwwDownload 0",
        # 1 = no heartbeats to the public master servers, but status requests (the player count)
        # are still answered. Not offered as a setting: a test server with 0 sent heartbeats
        # but never appeared in the masters' list from behind NAT (see the README).
        "set server.private 1",
        # No rotation file (see above): g_nextMap is set by config/map/*.cfg.
        "set g_initialMapRotation \"\"",
        "set g_mapConfigs map",
        "set g_logFileSync 1",
        "map " + start,
    ]
    write(cfg_path, lines)
    os.makedirs(map_dir, exist_ok=True)
    for f in os.listdir(map_dir):
        if f.endswith(".cfg"):
            os.remove(os.path.join(map_dir, f))
    head = "// Written by BipOps at every start from the map rotation setting."
    write(os.path.join(map_dir, "default.cfg"), [head, "set g_nextMap " + rotation[0]], 0o644)
    for i, m in enumerate(rotation):
        write(os.path.join(map_dir, m + ".cfg"), [head, "set g_nextMap " + rotation[(i + 1) % len(rotation)]], 0o644)
    write(args_path, ["-set", "net_port", str(port), "-set", "sv_maxclients", str(max_players)], 0o600)
    print("[bipops] Settings: name=%r max_players=%d time_limit=%d bots=%d/team skill=%d team_balance=%s password=%s start_map=%s rotation=%s"
          % (name, max_players, time_limit, bots, bot_skill, str(balance).lower(),
             "set" if password else "none", start, ",".join(rotation)))


if __name__ == "__main__":
    main()
