#!/usr/bin/env python3
# DDNet server info probe for start.sh (no login; the same request the in-game server
# browser sends).
#
#   ddnet-info.py <host> <port>
#
# Sends one extended info request ("gie3" in a DDNet "xe" connless packet, answered with
# "iext") and prints "clients=<n> max=<m> players=<p> map=<map>" on success, exit 0. Exit 1 when
# no valid reply came within 3 s. The extended reply counts every connected client exactly
# (up to 128; the vanilla reply stops at 16). Spectators and dummies are clients too.
# Player-chosen text (names, clan) only appears after these fields, so it cannot change them.
import os
import socket
import sys


def main():
    host, port = sys.argv[1], int(sys.argv[2])
    token = os.urandom(1)
    extra = os.urandom(2)
    # Connless packet with DDNet's extended header: "xe" + 2 extra token bytes + 2 padding
    # bytes, then the 0.6 request "\xff\xff\xff\xffgie3" + 1 token byte.
    packet = b"xe" + extra + b"\xff\xff" + b"\xff\xff\xff\xffgie3" + token
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(3)
    try:
        sock.sendto(packet, (host, port))
        while True:
            data, _ = sock.recvfrom(4096)
            at = data.find(b"\xff\xff\xff\xffiext")
            if at < 0:
                continue
            fields = data[at + 8:].split(b"\x00")
            # token, version, name, map, map crc, map size, gametype, flags,
            # players, max players, clients, max clients, extra, then the client list
            if len(fields) < 12:
                continue
            want = (extra[0] << 16) | (extra[1] << 8) | token[0]
            if fields[0].decode("ascii", "replace") != str(want):
                continue
            players, clients, max_clients = int(fields[8]), int(fields[10]), int(fields[11])
            mapname = fields[3].decode("utf-8", "replace").replace("\n", " ")
            print("clients=%d max=%d players=%d map=%s" % (clients, max_clients, players, mapname))
            return 0
    except (OSError, ValueError):
        return 1


if __name__ == "__main__":
    sys.exit(main())
