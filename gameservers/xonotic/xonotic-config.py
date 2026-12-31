#!/usr/bin/env python3
# Writes the Xonotic server config (server.cfg) for start.sh from the environment.
#
#   xonotic-config.py <out file> [<saved ban list file>]
#
# The server reads its config as console commands (DarkPlaces cmd.c): a line break or a ';'
# outside quotes ends a command, '//' outside quotes starts a comment, inside quotes only \"
# and \\ are escapes, and '$name' / '${name}' ANYWHERE in the line (inside quotes too) is
# replaced with the value of that setting before the line runs ('$$' is a literal '$'). So
# every free-text value is: control characters (line breaks) removed, cut to a byte length on
# a UTF-8 character boundary, '\' and '"' escaped, '$' doubled, and the result put in quotes. A
# value can then never end its string early, start another command or print another setting
# (such as a password).
#
# Prints one summary line without any password.
import os
import re
import sys

GAMETYPES = {
    # id: (name, score limit setting for that mode, or None = fraglimit_override)
    "dm": ("Deathmatch", None),
    "tdm": ("Team Deathmatch", "g_tdm_point_limit"),
    "ctf": ("Capture the Flag", "capturelimit_override"),
    "ca": ("Clan Arena", "g_ca_point_limit"),
    "ft": ("Freeze Tag", "g_freezetag_point_limit"),
    "dom": ("Domination", "g_domination_point_limit"),
    "kh": ("Key Hunt", "g_keyhunt_point_limit"),
    "lms": ("Last Man Standing", "g_lms_lives_override"),
    "ka": ("Keepaway", "g_keepaway_point_limit"),
    "duel": ("Duel", None),
}
# Modes the end-of-match vote offers (each has several official maps, see the README).
VOTE_GAMETYPES = "dm tdm ctf ca ft dom kh lms ka duel"

# Commands the admin password (restricted rcon) may run. Map, match, team, bot and kick/ban
# commands only: no exec, set, writeconfig, curl, quit or port/password changes.
ADMIN_COMMANDS = [
    "restart", "fraglimit", "timelimit", "chmap", "gotomap", "nextmap", "endmatch",
    "reducematchtime", "extendmatchtime", "allready", "resetmatch", "kick", "kickban",
    "cointoss", "movetoauto", "shuffleteams", "bots", "nobots", "movetored", "movetoblue",
    "movetoyellow", "movetopink", "movetospec", "status", "who", "say", "banlist", "unban",
    "teamstatus", "gametype",
]


def text(name, default, max_bytes):
    value = os.environ.get(name)
    if value is None:
        value = default
    value = "".join(ch for ch in value if ch >= " " and ch != "\x7f")
    raw = value.encode("utf-8", "ignore")[:max_bytes]
    return raw.decode("utf-8", "ignore").strip()


def quote(value):
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("$", "$$") + '"'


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


def write(path, lines):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    os.replace(tmp, path)


def main():
    out = sys.argv[1]
    bans_file = sys.argv[2] if len(sys.argv) > 2 else None

    port = number("XONOTIC_PORT", 26000, 1, 65535)
    # The client puts the server name into a quoted console command of its own: a '"' in the
    # name ends that string, and the rest runs ON EVERY JOINING CLIENT (a name with '"; quit;'
    # made the real 0.8.6 client quit right after joining). '\' separates the fields of the info
    # reply that server browsers read, and '$' is expanded by consoles. So in the name '"' becomes
    # "'", and '\' and '$' are dropped.
    name = text("XONOTIC_SERVER_NAME", "BipOps Xonotic Server", 120).replace('"', "'")
    name = name.replace("\\", "").replace("$", "").strip() or "BipOps Xonotic Server"
    motd = text("XONOTIC_MOTD", "Welcome! Have fun.", 400)
    max_players = number("XONOTIC_MAX_PLAYERS", 16, 2, 32)

    gametype = os.environ.get("XONOTIC_GAMETYPE", "dm").strip().lower() or "dm"
    if gametype not in GAMETYPES:
        print("[bipops] WARNING: game mode %r is not one of %s; using dm." % (gametype, ", ".join(GAMETYPES)))
        gametype = "dm"
    time_limit = number("XONOTIC_TIME_LIMIT", -1, -1, 300)
    score_limit = number("XONOTIC_SCORE_LIMIT", -1, -1, 10000)
    bots = number("XONOTIC_BOTS", 0, 0, 32)
    bots = min(bots, max_players)
    skill = number("XONOTIC_BOT_SKILL", 5, 0, 10)
    map_vote = flag("XONOTIC_MAP_VOTING", True)
    mode_vote = flag("XONOTIC_GAMETYPE_VOTING", False)
    player_votes = flag("XONOTIC_PLAYER_VOTES", True)

    # Space-separated entries in an rcon password are separate passwords (user:pass lists), so
    # whitespace is removed.
    admin_pw = re.sub(r"\s+", "", text("XONOTIC_ADMIN_PASSWORD", "", 120))

    # The ban list start.sh saved from the last run (a dedicated server never writes its own
    # config.cfg): only ban list characters, else it is ignored.
    bans = ""
    if bans_file and os.path.isfile(bans_file):
        with open(bans_file, encoding="utf-8", errors="replace") as f:
            saved = f.read().strip()
        if re.fullmatch(r"[A-Za-z0-9.:+/= -]{0,8000}", saved):
            bans = " ".join(saved.split())
        else:
            print("[bipops] WARNING: %s holds unexpected characters; bans not loaded." % bans_file)

    lines = [
        "// Written by BipOps start.sh at every start; edits here are lost.",
        "port %d" % port,
        "hostname " + quote(name),
        "sv_motd " + quote(motd),
        "maxplayers %d" % max_players,
        "gametype %s" % gametype,
        # All official maps that support the mode (an empty list is autodetected per mode).
        'g_maplist ""',
        "g_maplist_shuffle 1",
        "timelimit_override %d" % time_limit,
    ]
    limit_cvar = GAMETYPES[gametype][1]
    if limit_cvar is None:
        lines.append("fraglimit_override %d" % score_limit)
    else:
        lines.append("fraglimit_override -1")
        lines.append("%s %d" % (limit_cvar, score_limit))
    lines += [
        "minplayers %d" % bots,
        "minplayers_per_team 0",
        "bot_number 0",
        "skill %d" % skill,
        "g_maplist_votable %d" % (6 if map_vote else 0),
        "sv_vote_gametype %d" % (1 if mode_vote else 0),
        "sv_vote_gametype_options " + quote(VOTE_GAMETYPES),
        "sv_vote_call %d" % (1 if player_votes else 0),
        # No vote masters: a master could run commands without a vote.
        "sv_vote_master 0",
        "sv_vote_master_callable 0",
        'sv_vote_master_password ""',
        # Admin: restricted rcon only. Full rcon (rcon_password) stays empty: it could run any
        # console command, including curl downloads, writeconfig and port or password changes.
        "rcon_secure 1",
        'rcon_password ""',
        "rcon_restricted_password " + quote(admin_pw),
        "rcon_restricted_commands " + quote(" ".join(ADMIN_COMMANDS)),
        # Never listed publicly: players join by address (see the README).
        "sv_public 0",
        # No data to outside servers and no downloads: libcurl off for the whole engine (stats
        # submit, weapon stats, ban sync, the console curl command), and no download URLs or
        # packages handed to clients.
        "cl_curl_enabled 0",
        'g_playerstats_gamereport_uri ""',
        'g_playerstats_playerbasic_uri ""',
        'g_playerstats_playerdetail_uri ""',
        'sv_weaponstats_file ""',
        'g_ban_sync_uri ""',
        'g_ban_sync_trusted_servers ""',
        'sv_curl_defaulturl ""',
        'sv_curl_serverpackages ""',
        "sv_curl_serverpackages_auto 0",
        "sv_allowdownloads 0",
        # Plain log lines (no colour codes), no log file (the platform keeps stdout).
        "sys_colortranslation 0",
        'log_file ""',
        "sv_eventlog 0",
        "sv_status_privacy 1",
        # No hidden test maps in the map list or the map vote.
        "g_maplist_allow_hidden 0",
        # Bans kept from the last run (IP or key id, then seconds left, per entry).
        "g_banned_list " + quote(bans),
    ]

    write(out, lines)

    limit_text = "map default" if score_limit < 0 else ("none" if score_limit == 0 else str(score_limit))
    time_text = "map default" if time_limit < 0 else ("none" if time_limit == 0 else "%d min" % time_limit)
    print("[bipops] Server: port %d, mode %s (%s), max %d players, bots fill to %d (skill %d), time limit %s, "
          "score limit %s, map vote %s, mode vote %s, player votes %s, admin (restricted rcon) %s, "
          "saved bans %s, public listing off, stats and downloads off"
          % (port, gametype, GAMETYPES[gametype][0], max_players, bots, skill, time_text, limit_text,
             "on" if map_vote else "off", "on" if mode_vote else "off", "on" if player_votes else "off",
             "set" if admin_pw else "nobody", "loaded" if bans else "none"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
