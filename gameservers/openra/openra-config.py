#!/usr/bin/env python3
# OpenRA settings writer for start.sh.
#
#   openra-config.py settings <support dir> <port> <map uid or "">
#       Writes <support dir>/settings.yaml (the server's own settings file, read at start before
#       the command line) and motd.txt from the OPENRA_* env vars. The password goes only into
#       this file (mode 600), never onto the command line, so it is not in the process list.
#   openra-config.py findmap <mod dir> <query>
#       Prints the path of the lobby map whose title (case-insensitive) or file/folder name is
#       <query>, and exits 1 when there is none. Mission and hidden maps are skipped.
#
# settings.yaml is MiniYaml: one "Key: value" per line, "#" starts a comment unless it is written
# "\#", and leading/trailing spaces are dropped. Values are cleaned of control characters (no
# value can start a new line, so none can add a setting or a log line) and "#" is escaped.
import os
import re
import sys
import zipfile


def clean(value, limit=200):
    value = "".join(ch for ch in value if ch >= " " and ch != "\x7f")
    return value.strip()[:limit].replace("#", "\\#")


def flag(name, default):
    value = os.environ.get(name, "").strip().lower()
    if value in ("1", "true", "yes", "on"):
        return "True"
    if value in ("0", "false", "no", "off"):
        return "False"
    return default


def write_settings(support, port, map_uid):
    name = clean(os.environ.get("OPENRA_SERVER_NAME", "")) or "BipOps OpenRA Server"
    password = clean(os.environ.get("OPENRA_PASSWORD", ""), 64)
    lines = [
        "Server:",
        "\tName: " + name,
        "\tListenPort: %d" % port,
        "\tPassword: " + password,
        "\tMap: " + map_uid,
        "\tEnableSingleplayer: " + flag("OPENRA_ENABLE_SINGLEPLAYER", "True"),
        "\tEnableVoteKick: " + flag("OPENRA_ENABLE_VOTE_KICK", "True"),
        "\tRecordReplays: " + flag("OPENRA_RECORD_REPLAYS", "False"),
        # No outside services: no public list (the master server would get the inside port),
        # no maps from the Resource Center (player-made maps with their own licences), no
        # UPnP/NAT-PMP, no OpenRA forum accounts. GeoIP uses the database in the install (no
        # outside call): players see each other's country. Anonymised addresses are not shared.
        "\tAdvertiseOnline: False",
        "\tQueryMapRepository: False",
        "\tDiscoverNatDevices: False",
        "\tRequireAuthentication: False",
        "\tEnableGeoIP: True",
        "\tShareAnonymizedIPs: False",
        "\tEnableSyncReports: False",
        "\tEnableLintChecks: True",
        "Debug:",
        "\tCheckVersion: False",
        "\tSendSystemInformation: False",
        "",
    ]
    path = os.path.join(support, "settings.yaml")
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)

    motd = os.environ.get("OPENRA_MOTD", "Welcome, have fun and good luck!")
    motd = "".join(ch for ch in motd if ch >= " " and ch != "\x7f").strip()[:500]
    with open(os.path.join(support, "motd.txt"), "w", encoding="utf-8") as f:
        f.write(motd)


def map_yaml(path):
    if path.endswith(".oramap"):
        with zipfile.ZipFile(path) as z:
            return z.read("map.yaml").decode("utf-8", "replace")
    with open(os.path.join(path, "map.yaml"), encoding="utf-8", errors="replace") as f:
        return f.read()


def find_map(mod_dir, query):
    query = query.strip().lower()
    maps = os.path.join(mod_dir, "maps")
    for entry in sorted(os.listdir(maps)):
        path = os.path.join(maps, entry)
        try:
            text = map_yaml(path)
        except (OSError, KeyError, zipfile.BadZipFile):
            continue
        top = dict(m.groups() for m in re.finditer(r"^(\w+):[ \t]*(.*?)[ \t]*$", text, re.M))
        if "Lobby" not in top.get("Visibility", "Lobby"):
            continue
        names = {top.get("Title", "").lower(), entry.lower(), re.sub(r"\.oramap$", "", entry.lower())}
        if query in names:
            print(path)
            return 0
    return 1


def prune_maps(mod_dir):
    # Keep only maps players can pick in a lobby that were made for OpenRA. Missions and the
    # menu background map are not playable on a dedicated server, and maps whose author is
    # Westwood Studios were converted from EA's original games (see README "Licences").
    import shutil
    maps = os.path.join(mod_dir, "maps")
    kept = dropped = 0
    for entry in sorted(os.listdir(maps)):
        path = os.path.join(maps, entry)
        try:
            text = map_yaml(path)
        except (OSError, KeyError, zipfile.BadZipFile):
            text = ""
        top = dict(m.groups() for m in re.finditer(r"^(\w+):[ \t]*(.*?)[ \t]*$", text, re.M))
        if text and "Lobby" in top.get("Visibility", "Lobby") and "westwood" not in top.get("Author", "").lower():
            kept += 1
            continue
        if os.path.isdir(path):
            shutil.rmtree(path)
        else:
            os.remove(path)
        dropped += 1
    print("%d lobby maps kept, %d missions and converted Westwood maps left out" % (kept, dropped))
    return 0 if kept else 1


def main():
    if sys.argv[1] == "prunemaps":
        return prune_maps(sys.argv[2])
    if sys.argv[1] == "settings":
        write_settings(sys.argv[2], int(sys.argv[3]), sys.argv[4])
        return 0
    if sys.argv[1] == "findmap":
        return find_map(sys.argv[2], sys.argv[3])
    return 2


if __name__ == "__main__":
    sys.exit(main())
