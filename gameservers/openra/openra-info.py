#!/usr/bin/env python3
# OpenRA server info probe for start.sh (no login; the LAN query the in-game server browser sends).
#
#   openra-info.py <host> <game port>
#
# The dedicated server answers BeaconLib probes on UDP 35891 (inside the container only; the port
# is not published) with the same game record it would send to the master server: a probe is the
# beacon type "OpenRALANGame" with a 2-byte big-endian length in front, and the reply is that
# prefix, a 2-byte advertised port and the length-prefixed record. Prints
# "players=<n> spectators=<s> bots=<b> state=<waiting|playing> max=<m> map=<uid>" and exits 0
# when a record for a server on <game port> came back within 3 s, else exits 1.
#
# The server counts the record's Players (humans in a slot), Spectators and Bots itself
# (GameServer.ToPOSTData). Every value is read only from the first tab-indented line with its
# key, before the Clients block. Player names cannot hold ":", "#", tabs or new lines (the
# server removes them), so no name can fake one of these lines.
import socket
import struct
import sys

BEACON_PORT = 35891
TYPE = b"OpenRALANGame"


def main():
    host, game_port = sys.argv[1], int(sys.argv[2])
    probe = struct.pack(">H", len(TYPE)) + TYPE
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(3)
    try:
        sock.sendto(probe, (host, BEACON_PORT))
        while True:
            data, _ = sock.recvfrom(65535)
            if not data.startswith(probe) or len(data) < len(probe) + 4:
                continue
            (length,) = struct.unpack(">H", data[len(probe) + 2:len(probe) + 4])
            record = data[len(probe) + 4:len(probe) + 4 + length].decode("utf-8", "replace")
            info = {}
            for line in record.split("\n"):
                if line.startswith("\tClients:"):
                    break
                if line.startswith("\t") and not line.startswith("\t\t") and ":" in line:
                    key, value = line[1:].split(":", 1)
                    info.setdefault(key.strip(), value.strip())
            if not info.get("Address", "").endswith(":%d" % game_port):
                continue
            state = {"1": "waiting", "2": "playing"}.get(info.get("State", ""), "")
            if not state or not info.get("Map"):
                return 1
            print("players=%d spectators=%d bots=%d state=%s max=%d map=%s" % (
                int(info["Players"]), int(info["Spectators"]), int(info["Bots"]), state,
                int(info.get("MaxPlayers", "0")), info["Map"]))
            return 0
    except (OSError, ValueError, KeyError):
        return 1


if __name__ == "__main__":
    sys.exit(main())
