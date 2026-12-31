#!/usr/bin/env python3
# Unvanquished server info probe for start.sh (no login; the request the in-game server browser
# and the master servers send).
#
#   unvanquished-info.py <host> <port>
#
# Sends one Daemon "getinfo <challenge>" connectionless packet and reads the "infoResponse"
# reply. Prints "players=<n> bots=<b> max=<m> map=<map>" and exits 0 when the server answered
# with a map loaded; exit 1 when no valid reply came within 3 s.
#
# The engine builds the reply itself (sv_main.cpp SVC_Info): "clients" counts connected human
# clients only and "bots" the bots (checked on 0.56.2: 6 bots and no player read clients=0
# bots=6, one real client joining made it clients=1). Both come before the server name in the
# reply and keys are read first-wins, so no player name or chat text can change them.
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
        head = b"\xff\xff\xff\xffinfoResponse\n"
        while True:
            data, _ = sock.recvfrom(8192)
            if not data.startswith(head):
                continue
            parts = data[len(head):].decode("utf-8", "replace").split("\\")
            info = {}
            for i in range(1, len(parts) - 1, 2):
                info.setdefault(parts[i], parts[i + 1])
            if info.get("challenge") != challenge:
                continue
            mapname = info.get("mapname", "")
            if not mapname:
                return 1
            print("players=%d bots=%d max=%d map=%s"
                  % (int(info["clients"]), int(info.get("bots", "0")), int(info["sv_maxclients"]), mapname))
            return 0
    except (OSError, ValueError, KeyError):
        return 1


if __name__ == "__main__":
    sys.exit(main())
