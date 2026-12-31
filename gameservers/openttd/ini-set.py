#!/usr/bin/env python3
"""Set keys in an OpenTTD .cfg (ini) file in place, keeping every other line.

Usage: ini-set.py <file> <section> <key> <value> [<section> <key> <value> ...]

OpenTTD rewrites openttd.cfg, private.cfg and secrets.cfg at exit with its live values, so
start.sh sets only the keys BipOps manages, at every start, and leaves the rest as the
server (or an admin) wrote it.

Values are made line-safe: control characters (line breaks included) are dropped, so a value
can never end its line and add a key or a [section] of its own. A value that is not a plain
word or number is written in double quotes; OpenTTD's ini reader strips one leading and one
trailing quote and keeps everything between them as is. A missing section or key is added.
"""
import os
import re
import sys
import tempfile

PLAIN = re.compile(r"^[A-Za-z0-9_.+-]*$")
SECTION = re.compile(r"^\s*\[([^\]]*)\]\s*$")


def clean(value):
    return "".join(ch for ch in value if ch >= " " and ch != "\x7f").strip()


def render(key, value):
    value = clean(value)
    if PLAIN.match(value):
        return f"{key} = {value}".rstrip() if value else f"{key} = "
    return f'{key} = "{value}"'


def main(argv):
    if len(argv) < 5 or (len(argv) - 2) % 3 != 0:
        sys.stderr.write(__doc__)
        return 2
    path = argv[1]
    items = [(argv[i], argv[i + 1], argv[i + 2]) for i in range(2, len(argv), 3)]
    try:
        with open(path, encoding="utf-8", errors="surrogateescape") as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        lines = []

    for section, key, value in items:
        line = render(key, value)
        start = None
        end = len(lines)
        for i, text in enumerate(lines):
            m = SECTION.match(text)
            if not m:
                continue
            if start is None and m.group(1) == section:
                start = i
            elif start is not None:
                end = i
                break
        if start is None:
            if lines and lines[-1].strip():
                lines.append("")
            lines += [f"[{section}]", line]
            continue
        key_re = re.compile(r"^\s*" + re.escape(key) + r"\s*=")
        for i in range(start + 1, end):
            if key_re.match(lines[i]):
                lines[i] = line
                break
        else:
            # After the section's last non-blank line.
            pos = end
            while pos > start + 1 and not lines[pos - 1].strip():
                pos -= 1
            lines.insert(pos, line)

    directory = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".ini-set.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write("\n".join(lines) + "\n")
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
