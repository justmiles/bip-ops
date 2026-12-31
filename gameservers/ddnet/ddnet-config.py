#!/usr/bin/env python3
# Writes the DDNet server config (autoexec_server.cfg) for start.sh from the environment.
#
#   ddnet-config.py <out file> <admin password file>
#
# The server reads its config as console commands: one per line, also split at ';' outside
# quotes, '#' starts a comment, and a quoted value ends at the next unescaped '"'. Inside quotes
# only \" and \\ are escapes. So every free-text value is: control characters (line breaks)
# removed, cut to a byte length that keeps the whole line under the console's 511-byte line
# buffer (on a UTF-8 character boundary), '\' and '"' escaped, and the result put in quotes. A
# value can then never end its string early or start another command.
#
# Prints one summary line without any password. The admin (full rcon) password is the
# DDNET_RCON_PASSWORD setting, or a random one written to the admin password file (mode 600)
# so the server never makes up and logs its own.
import os
import re
import secrets
import sys

RACE_MAPS = ["Tutorial", "LearnToPlay", "Gold Mine", "Sunny Side Up", "Tsunami"]
TEAMS = {"optional": 1, "off": 0, "required": 2, "solo": 3}


def text(name, default, max_bytes):
    value = os.environ.get(name)
    if value is None:
        value = default
    value = "".join(ch for ch in value if ch >= " " and ch != "\x7f")
    raw = value.encode("utf-8", "ignore")[:max_bytes]
    return raw.decode("utf-8", "ignore").strip()


def quote(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def number(name, default, low, high):
    value = os.environ.get(name, "").strip()
    if re.fullmatch(r"[0-9]{1,6}", value) and low <= int(value) <= high:
        return int(value)
    if value:
        print("[bipops] WARNING: %s=%r is not a number from %d to %d; using %d." % (name, value, low, high, default))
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


def write(path, lines):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(tmp, path)


def main():
    out, admin_file = sys.argv[1], sys.argv[2]

    port = number("DDNET_PORT", 8303, 1, 65535)
    name = text("DDNET_SERVER_NAME", "BipOps DDNet Server", 120) or "BipOps DDNet Server"
    password = text("DDNET_PASSWORD", "", 120)
    motd = text("DDNET_MOTD", "Welcome! Type /help in chat for commands.", 400)
    max_clients = number("DDNET_MAX_CLIENTS", 32, 2, 128)
    per_ip = number("DDNET_MAX_CLIENTS_PER_IP", 8, 1, 128)
    per_ip = min(per_ip, max_clients)

    map_name = text("DDNET_MAP", "Tutorial", 64)
    match = [m for m in RACE_MAPS if m.lower() == map_name.lower()]
    if not match:
        print("[bipops] WARNING: map %r is not one of %s; using Tutorial." % (map_name, ", ".join(RACE_MAPS)))
        map_name = "Tutorial"
    else:
        map_name = match[0]

    teams_key = os.environ.get("DDNET_TEAMS", "optional").strip().lower() or "optional"
    if teams_key not in TEAMS:
        print("[bipops] WARNING: teams %r is not one of %s; using optional." % (teams_key, ", ".join(TEAMS)))
        teams_key = "optional"
    vote_kick = flag("DDNET_VOTE_KICK", True)
    map_votes = flag("DDNET_MAP_VOTES", True)

    admin_pw = text("DDNET_RCON_PASSWORD", "", 120)
    admin_set = bool(admin_pw)
    if not admin_pw:
        admin_pw = secrets.token_urlsafe(24)
    mod_pw = text("DDNET_RCON_MOD_PASSWORD", "", 120)
    if mod_pw and mod_pw == admin_pw:
        print("[bipops] WARNING: the moderator password is the admin password; moderator login turned off.")
        mod_pw = ""

    lines = [
        "# Written by BipOps start.sh at every start; edits here are lost.",
        "sv_port %d" % port,
        'bindaddr ""',
        "sv_max_clients %d" % max_clients,
        "sv_max_clients_per_ip %d" % per_ip,
        "sv_name " + quote(name),
        "password " + quote(password),
        "sv_motd " + quote(motd),
        "sv_welcome \"\"",
        "sv_map " + quote(map_name),
        "sv_vote_kick %d" % (1 if vote_kick else 0),
        # Rcon: full access only with the admin password; no helper logins.
        "sv_rcon_password " + quote(admin_pw),
        "sv_rcon_mod_password " + quote(mod_pw),
        'sv_rcon_helper_password ""',
        # Never listed publicly: players join by address (see the README).
        "sv_register 0",
        "sv_register_port 0",
        # External console closed (it is only read at start, so rcon cannot open it later).
        "ec_port 0",
        'ec_bindaddr "localhost"',
        'ec_password ""',
        # No cheats (ranks only count without them), no recordings, never stop by itself.
        "sv_test_cmds 0",
        "sv_auto_demo_record 0",
        "sv_tee_historian 0",
        "sv_shutdown_when_empty 0",
        # Log to stdout only (the platform keeps the log), ranks in the user dir.
        'logfile ""',
        "loglevel 0",
        'sv_sqlite_file "ddnet-server.sqlite"',
        # From the game's stock config.
        "sv_rescue 1",
        "sv_rescue_delay 5",
        "sv_pauseable 0",
        "sv_tournament_mode 0",
        "sv_ddrace_rules 1",
        "sv_tune_reset 1",
        "sv_ddrace_tune_reset 1",
        'sv_announcement_filename "announcement.txt"',
        'sv_reset_file "reset.cfg"',
    ]
    if map_votes:
        for m in RACE_MAPS:
            lines.append("add_vote %s %s" % (quote("Map: " + m), quote("change_map " + quote(m))))
    # The stock config's extra rights for helpers and moderators, logged as errors only (each
    # line would print three "access ... enabled" lines at boot).
    lines.append("stdout_output_level -1")
    for cmd in ("left", "right", "up", "down", "super", "unsuper", "tele", "totele", "totelecp",
                "logout", "ninja", "grenade", "shotgun", "laser", "weapons", "unweapons", "unlaser",
                "unshotgun", "ungrenade", "unsolo", "undeep", "status"):
        lines.append("access_level %s helper" % cmd)
    for cmd in ("ban", "unban", "ban_range", "unban_range", "unban_all", "bans", "bans_save", "kick",
                "force_vote", "moderate"):
        lines.append("access_level %s moderator" % cmd)
    lines.append("stdout_output_level 0")

    write(out, lines)
    # The server sets sv_team back to 1 at every map load (sv_ddrace_tune_reset), then runs
    # sv_reset_file: the team mode has to be set there to hold on every map.
    write(os.path.join(os.path.dirname(out), "reset.cfg"),
          ["# Written by BipOps start.sh; run by the server at every map load.",
           "sv_team %d" % TEAMS[teams_key]])

    fd = os.open(admin_file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(admin_pw + "\n")

    print("[bipops] Server: port %d, map %s, max %d players (%d per IP address), password %s, teams %s, "
          "vote kick %s, map votes %s, admin rcon %s, moderator rcon %s, public listing off"
          % (port, map_name, max_clients, per_ip, "set" if password else "none", teams_key,
             "on" if vote_kick else "off", "on" if map_votes else "off",
             "set" if admin_set else "nobody (random)", "set" if mod_pw else "none"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
