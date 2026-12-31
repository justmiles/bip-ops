#!/usr/bin/env python3
"""Ask a Hypersomnia server for its heartbeat over the game port (UDP).

Usage: hypersomnia-info.py <host> <port>

This is the request the game itself sends to a server the server list does not have (a favorite
added by hand): an auxiliary packet (marker 200, command 3 = gameserver_heartbeat_request, a random
64-bit sequence), padded to 1200 bytes or the server ignores it. The server answers with:

  u64 magic 0x48534842454154, u64 the request's sequence, u16 first port, u16 number of ports
  (the header struct: 24 bytes with its padding), then the heartbeat (server name, arena, game
  mode: each a u32 length and the bytes; then u8 humans online, u8 everyone online with the
  bots, u8 slots; then more), and at the end its Ed25519 public key (32 bytes) and the signature
  (64 bytes) of "hs-ping-v1" + everything before the key (src/application/masterserver/
  heartbeat_on_ping.h and server_heartbeat.h in the game's source).

Only a reply with the right magic, our sequence and a good signature counts. Prints one line:
  humans=<n> online=<n> slots=<n> arena=<name>
and exits 0, or exits 1 when there is no good answer within 2 s.
"""

import os
import socket
import struct
import sys
import time

MAGIC = 0x48534842454154


def query(host, port, timeout=2.0):
    seq = struct.unpack("<Q", os.urandom(8))[0]
    packet = bytes([200, 3]) + struct.pack("<Q", seq)
    packet += b"\0" * (1200 - len(packet))
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.settimeout(timeout)
        s.sendto(packet, (host, port))
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            s.settimeout(max(0.05, deadline - time.monotonic()))
            try:
                data, _ = s.recvfrom(65535)
            except socket.timeout:
                return None
            info = parse(data, seq)
            if info is not None:
                return info
    finally:
        s.close()
    return None


def parse(data, seq):
    if len(data) < 24 + 96:
        return None
    magic, got_seq, _first, _num = struct.unpack_from("<QQHH", data, 0)
    if magic != MAGIC or got_seq != seq:
        return None
    signed, key, sig = data[:-96], data[-96:-64], data[-64:]
    try:
        from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

        Ed25519PublicKey.from_public_bytes(key).verify(sig, b"hs-ping-v1" + signed)
    except ImportError:
        pass
    except Exception:
        return None
    off = 24
    strings = []
    for _ in range(3):
        if off + 4 > len(signed):
            return None
        (n,) = struct.unpack_from("<I", signed, off)
        off += 4
        if n > 200 or off + n > len(signed):
            return None
        strings.append(signed[off:off + n].decode("utf-8", "replace"))
        off += n
    if off + 3 > len(signed):
        return None
    humans, online, slots = signed[off], signed[off + 1], signed[off + 2]
    arena = "".join(ch for ch in strings[1] if ch.isalnum() or ch in "_-") or "-"
    return humans, online, slots, arena


def main():
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    info = query(sys.argv[1], int(sys.argv[2]))
    if info is None:
        return 1
    print("humans=%d online=%d slots=%d arena=%s" % info)
    return 0


if __name__ == "__main__":
    sys.exit(main())
