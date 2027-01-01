#!/usr/bin/env python3
"""TES3MP settings and log filter for BipOps.

settings <run dir> <config dir>
    Writes <config dir>/tes3mp-server.cfg (the server's own settings file) and
    <run dir>/bipops-settings.json (read by scripts/bipops.lua) from the TES3MP_* environment
    variables. The .cfg parser takes the rest of a line as the value and trims it, so control
    characters are dropped and values are trimmed and capped: no value can start a new line
    or setting. The Lua side gets JSON from an encoder, never Lua source.

clienthash
    Prints the hash a TES3MP 0.8.1 client sends for a password typed into a password dialog
    (GUIController::onInputBoxDone), for the password in TES3MP_ADMIN_PASSWORD.

filter
    Copies the server's output from stdin to stdout. The engine logs the password of a refused
    join ("Wrong server password <text> used by client at <address>"); that text is replaced,
    also when it spans lines. Lines starting with "[bipops" are indented, so no server or
    player text can pass for start.sh's own lines.
"""
import hashlib
import json
import os
import re
import signal
import sys

CONTROL = re.compile(r"[\x00-\x1f\x7f]")


def text(name, default, limit):
    value = CONTROL.sub("", os.environ.get(name, "")).strip()
    if not value:
        value = default
    return value[:limit].strip()


def number(name, default, low, high):
    raw = os.environ.get(name, "").strip()
    try:
        value = int(raw)
    except ValueError:
        return default
    return value if low <= value <= high else default


def boolean(name, default):
    raw = os.environ.get(name, "").strip().lower()
    if raw in ("true", "1", "yes", "on"):
        return True
    if raw in ("false", "0", "no", "off"):
        return False
    return default


def sha(value):
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def client_hash(password):
    first = sha(password)
    return sha(first + sha(sha(first)))


def admin_password():
    return CONTROL.sub("", os.environ.get("TES3MP_ADMIN_PASSWORD", ""))[:64]


def settings(run_dir, config_dir):
    port = number("TES3MP_PORT", 25565, 1, 65535)
    password = text("TES3MP_PASSWORD", "", 64)
    players = number("TES3MP_MAX_PLAYERS", 8, 1, 64)
    cfg = "\n".join([
        "[General]",
        "localAddress = 0.0.0.0",
        "port = %d" % port,
        "maximumPlayers = %d" % players,
        # Shown only on the public server list, which is off (players join by address).
        "hostname = BipOps TES3MP Server",
        "logLevel = 1",
        "password = %s" % password,
        "",
        "[Plugins]",
        "home = %s/server" % run_dir,
        "plugins = serverCore.lua",
        "",
        "[MasterServer]",
        "enabled = false",
        "address = master.tes3mp.com",
        "port = 25561",
        "rate = 10000",
        "",
    ])
    path = os.path.join(config_dir, "tes3mp-server.cfg")
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        f.write(cfg)
    os.chmod(path + ".tmp", 0o600)
    os.replace(path + ".tmp", path)

    admin = admin_password()
    lua = {
        "difficulty": number("TES3MP_DIFFICULTY", 0, -100, 100),
        "allowConsole": boolean("TES3MP_ALLOW_CONSOLE", False),
        "allowBedRest": boolean("TES3MP_ALLOW_BED_REST", True),
        "allowWildernessRest": boolean("TES3MP_ALLOW_WILDERNESS_REST", True),
        "allowWait": boolean("TES3MP_ALLOW_WAIT", True),
        "passTimeWhenEmpty": boolean("TES3MP_PASS_TIME_WHEN_EMPTY", False),
        "enforceDataFiles": boolean("TES3MP_ENFORCE_DATA_FILES", True),
        "maxClientsPerIP": number("TES3MP_MAX_CLIENTS_PER_IP", 3, 1, 64),
    }
    if admin:
        lua["adminHash"] = client_hash(admin)
    path = os.path.join(run_dir, "bipops-settings.json")
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(lua, f, ensure_ascii=True)
    os.chmod(path + ".tmp", 0o600)
    os.replace(path + ".tmp", path)

    summary = "port %d, max players %d, password %s, admin claim %s" % (
        port, players, "set" if password else "none",
        "on" if admin else "off")
    print(summary)


# The engine's own end of that line: the client's address and port.
TAIL = re.compile(r" used by client at [0-9a-fA-F.:]+\|[0-9]+\s*$")


def log_filter():
    # A stop sends TERM to every process of the game user at once. The filter keeps running
    # until the server has closed its output, so the server's last lines (its save on exit)
    # still reach the log.
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    stdin = sys.stdin.buffer
    out = sys.stdout.buffer
    hiding = 0
    for raw in iter(stdin.readline, b""):
        line = raw.decode("utf-8", "replace")
        if hiding:
            hiding -= 1
            match = TAIL.search(line)
            if match:
                hiding = 0
                line = "  (hidden)" + line[match.start():]
            else:
                continue
        elif "Wrong server password " in line:
            head = line[:line.index("Wrong server password ")] + "Wrong server password (hidden)"
            match = TAIL.search(line)
            if match:
                line = head + line[match.start():]
            else:
                # The refused password holds a line break: drop what follows up to the address.
                hiding = 20
                line = head + "\n"
        if line.startswith("[bipops"):
            line = " " + line
        out.write(line.encode("utf-8"))
        out.flush()


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "settings" and len(sys.argv) == 4:
        settings(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 2 and sys.argv[1] == "clienthash":
        print(client_hash(admin_password()))
    elif len(sys.argv) == 2 and sys.argv[1] == "filter":
        log_filter()
    else:
        sys.stderr.write("usage: tes3mp-config.py settings <run dir> <config dir> | clienthash | filter\n")
        sys.exit(2)


if __name__ == "__main__":
    main()
