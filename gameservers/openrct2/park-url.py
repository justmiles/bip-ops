#!/usr/bin/env python3
"""Check a starting-park link and pin it to a public address.

Usage: park-url.py <url>
Prints "<host> <port> <ip> <ext>" for curl --resolve, or an error on stderr (exit 1).
Accepted: https only, a host name or address, an optional port, a path ending in a park or
scenario file (.park .sv6 .sc6 .sv4 .sc4). Every address the name resolves to must be a
public one (no private, loopback, link-local, CGNAT, multicast or reserved ranges), so the
download cannot reach a machine inside our network; curl then connects to that checked
address only and follows no redirects.
"""
import ipaddress
import socket
import sys
from urllib.parse import urlsplit

EXTS = ('park', 'sv6', 'sc6', 'sv4', 'sc4')


def fail(msg):
    print(msg, file=sys.stderr)
    sys.exit(1)


def main(url):
    if len(url) > 2000 or any(ord(c) < 33 or ord(c) == 127 for c in url):
        fail('The park link must be one line without spaces.')
    u = urlsplit(url)
    if u.scheme != 'https' or not u.hostname or u.username or u.password:
        fail('The park link must start with https:// and name a host (no user or password).')
    try:
        port = u.port or 443
    except ValueError:
        fail('The park link has an invalid port.')
    ext = u.path.rsplit('.', 1)[-1].lower() if '.' in u.path.rsplit('/', 1)[-1] else ''
    if ext not in EXTS:
        fail('The park link must end in a park or scenario file: ' + ', '.join('.' + e for e in EXTS) + '.')
    try:
        infos = socket.getaddrinfo(u.hostname, port, proto=socket.IPPROTO_TCP)
    except OSError as e:
        fail(f'Cannot resolve {u.hostname}: {e}')
    addrs = sorted({i[4][0] for i in infos})
    if not addrs:
        fail(f'{u.hostname} has no address.')
    for a in addrs:
        ip = ipaddress.ip_address(a.split('%')[0])
        if not ip.is_global or ip.is_multicast:
            fail(f'{u.hostname} resolves to a non-public address ({ip}); the park link is refused.')
    v4 = [a for a in addrs if ':' not in a]
    ip = (v4 or addrs)[0]
    print(u.hostname, port, f'[{ip}]' if ':' in ip else ip, ext)


if __name__ == '__main__':
    if len(sys.argv) != 2:
        fail('usage: park-url.py <url>')
    main(sys.argv[1])
