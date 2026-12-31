#!/usr/bin/env python3
# Xonotic server info probe for start.sh (no login; the request the in-game server browser and
# the master servers send).
#
#   xonotic-info.py <host> <port>
#
# Sends one DarkPlaces "getinfo <challenge>" connectionless packet and reads the
# "infoResponse" reply. Prints "players=<n> clients=<c> bots=<b> max=<m> map=<map>
# mode=<gametype>" and exits 0 when the server answered with a running match on a real map;
# exit 1 when no valid reply came within 3 s or the server is still on its _init map.
#
# The engine builds the reply itself (netconn.c NetConn_BuildStatusResponse): "clients" counts
# every connected client slot, "bots" those without a network connection, so players =
# clients - bots. Both come before the server name and map, and the game's own status text
# ("qcstatus", with the mode) has backslashes removed, so no name or chat text can change them.
import os
import socket
import sys


def main():
    host, port = sys.argv[1], int(sys.argv[2])
    challenge = os.urandom(6).hex()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(3)
    try:
        sock.sendto(b"\xff\xff\xff\xffgetinfo " + challenge.encode(), (host, port))
        while True:
            data, _ = sock.recvfrom(4096)
            head = b"\xff\xff\xff\xffinfoResponse\n"
            if not data.startswith(head):
                continue
            parts = data[len(head):].decode("utf-8", "replace").split("\\")
            info = {}
            # "\key\value\key\value..." (leading backslash): keep the FIRST value of each key.
            for i in range(1, len(parts) - 1, 2):
                info.setdefault(parts[i], parts[i + 1])
            if info.get("challenge") != challenge:
                continue
            clients, bots, max_clients = int(info["clients"]), int(info["bots"]), int(info["sv_maxclients"])
            mapname = info.get("mapname", "")
            mode = info.get("qcstatus", "").split(":")[0]
            if not mapname or mapname.startswith("_init") or not mode:
                return 1
            print("players=%d clients=%d bots=%d max=%d map=%s mode=%s"
                  % (max(0, clients - bots), clients, bots, max_clients, mapname, mode))
            return 0
    except (OSError, ValueError, KeyError):
        return 1


if __name__ == "__main__":
    sys.exit(main())
