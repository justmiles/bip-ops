#!/usr/bin/env python3
"""Ask a Hurry Curry! server who is playing, over its own game protocol.

Usage: hurrycurry-info.py HOST PORT

Opens a WebSocket to the game port, the way the game's own client does, and reads what
the server sends every new connection before it joins: a "version" packet, the server
and map data, one "add_player" per player in the running game (lobby or kitchen), and
then "set_ingame". It never sends "join", so it is not a player, and it closes the
connection right after.

Then it waits for the "spectator_count" the server broadcasts after every new
connection: connections without a player (people watching, or players the server
removed after 60 s without input), this probe included.

Prints one line: "people=P chefs=N spectators=S major=M name=<server name>" where N
counts the players of class "chef" (people playing), S the spectators other than
this probe, and P = N + S. Computer players ("bot", also from a remote bot program,
which has a player and so is no spectator) and customers are not counted.
Exits 1 when the server does not answer within the timeout.

Standard library only (no websocket module in the image).
"""

import base64
import json
import os
import socket
import struct
import sys

TIMEOUT = 8.0
SPECTATOR_WAIT = 3.0
MAX_FRAME = 16 * 1024 * 1024
MAX_PACKETS = 100000


def recv_exact(sock, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(min(n - len(buf), 65536))
        if not chunk:
            raise ConnectionError("connection closed")
        buf += chunk
    return bytes(buf)


def handshake(sock, host, port):
    key = base64.b64encode(os.urandom(16)).decode()
    req = (
        f"GET / HTTP/1.1\r\nHost: {host}:{port}\r\nUpgrade: websocket\r\n"
        f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
    )
    sock.sendall(req.encode())
    head = b""
    while b"\r\n\r\n" not in head:
        chunk = sock.recv(1)
        if not chunk:
            raise ConnectionError("closed during handshake")
        head += chunk
        if len(head) > 8192:
            raise ConnectionError("handshake reply too long")
    if not head.startswith(b"HTTP/1.1 101"):
        raise ConnectionError("no websocket upgrade")


def read_message(sock):
    """Returns (opcode, payload) of one whole message (continuation frames joined)."""
    data = bytearray()
    first_op = None
    while True:
        b0, b1 = recv_exact(sock, 2)
        fin, op, ln = b0 & 0x80, b0 & 0x0F, b1 & 0x7F
        if ln == 126:
            ln = struct.unpack(">H", recv_exact(sock, 2))[0]
        elif ln == 127:
            ln = struct.unpack(">Q", recv_exact(sock, 8))[0]
        if b1 & 0x80:
            mask = recv_exact(sock, 4)
        else:
            mask = None
        if ln > MAX_FRAME or len(data) + ln > MAX_FRAME:
            raise ConnectionError("message too large")
        payload = recv_exact(sock, ln)
        if mask:
            payload = bytes(c ^ mask[i % 4] for i, c in enumerate(payload))
        if op >= 0x8:  # control frame
            if op == 0x8:
                raise ConnectionError("server closed the connection")
            continue
        if first_op is None:
            first_op = op
        data += payload
        if fin:
            return first_op, bytes(data)


def close(sock):
    try:
        # Masked close frame (client frames must be masked), empty payload.
        sock.sendall(bytes([0x88, 0x80]) + os.urandom(4))
    except OSError:
        pass
    sock.close()


def main():
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    host, port = sys.argv[1], int(sys.argv[2])
    try:
        sock = socket.create_connection((host, port), timeout=TIMEOUT)
    except OSError:
        return 1
    sock.settimeout(TIMEOUT)
    chefs = set()
    spectators = None
    major = None
    name = ""
    try:
        handshake(sock, host, port)
        for _ in range(MAX_PACKETS):
            op, payload = read_message(sock)
            if op != 0x1:
                continue
            p = json.loads(payload)
            t = p.get("type")
            if t == "version":
                major = int(p.get("major"))
            elif t == "server_data":
                name = str(p.get("data", {}).get("name", "") if "data" in p else p.get("name", ""))
            elif t == "add_player" and p.get("class") == "chef":
                chefs.add(p.get("id"))
            elif t == "set_ingame" and p.get("state") is True:
                break
        else:
            return 1
        # Right after a connection the server broadcasts "spectator_count": connections
        # without a player, this probe included. It comes with the next tick (20 ms).
        sock.settimeout(SPECTATOR_WAIT)
        for _ in range(MAX_PACKETS):
            op, payload = read_message(sock)
            if op != 0x1:
                continue
            p = json.loads(payload)
            if p.get("type") == "spectator_count":
                spectators = max(int(p.get("count")) - 1, 0)
                break
            if p.get("type") == "add_player" and p.get("class") == "chef":
                chefs.add(p.get("id"))
            elif p.get("type") == "remove_player":
                chefs.discard(p.get("id"))
    except (OSError, ConnectionError, ValueError, TypeError, AttributeError):
        return 1
    finally:
        close(sock)
    if major is None or spectators is None:
        return 1
    # Only printable characters of the name, so it cannot start a new log line.
    name = "".join(c for c in name if c.isprintable())[:64]
    print(f"people={len(chefs) + spectators} chefs={len(chefs)} spectators={spectators} major={major} name={name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
