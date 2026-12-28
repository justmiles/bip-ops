#!/usr/bin/env python3
"""Merge BipOps-managed keys into a Chivalry (UE3) ini file in place.

usage: ini-merge.py <ini file> <spec file>

The server writes its own keys to PCServer-UDKGame.ini (BannedIDs when an admin
bans someone, every [AOC.*] default it knows about), so the file is edited in
place, never re-rendered. The spec file has one line per managed value:

    [Section]|Key|value

Every key named in the spec replaces ALL existing lines of that key in that
section (UE3 keys such as Maplist repeat: one line per entry), at the position
of the first old line, or at the end of the section. A missing section is
appended. Other lines are kept byte for byte. A spec line with an empty value
writes "Key=" (UE3 reads that as empty). Line endings are normalized to LF.
"""
import os
import sys
import tempfile


def main():
    path, spec_path = sys.argv[1], sys.argv[2]
    want = {}  # section -> {key: [values]}
    order = []  # (section, key) in spec order
    with open(spec_path, encoding="utf-8") as f:
        for raw in f:
            line = raw.rstrip("\n")
            if not line:
                continue
            section, key, value = line.split("|", 2)
            want.setdefault(section, {}).setdefault(key, []).append(value)
            if (section, key) not in order:
                order.append((section, key))

    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        lines = [l.rstrip("\r\n") for l in f]

    out = []
    section = None
    done = set()
    seen_sections = set()

    def flush(sec):
        # Keys of this section not written yet go at the end of the section.
        for s, k in order:
            if s == sec and (s, k) not in done:
                out.extend(f"{k}={v}" for v in want[s][k])
                done.add((s, k))

    for line in lines:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if section is not None:
                # Keep a blank separator line after the section's keys.
                trailing = []
                while out and out[-1] == "":
                    trailing.append(out.pop())
                flush(section)
                out.extend(trailing)
            section = stripped
            seen_sections.add(section)
            out.append(line)
            continue
        if section in want and "=" in line:
            key = line.split("=", 1)[0].strip()
            if key in want[section]:
                if (section, key) not in done:
                    out.extend(f"{key}={v}" for v in want[section][key])
                    done.add((section, key))
                continue
        out.append(line)
    if section is not None:
        flush(section)
    for s, _ in order:
        if s not in seen_sections:
            out.append("")
            out.append(s)
            seen_sections.add(s)
            flush(s)

    directory = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(prefix=".ini-merge.", dir=directory)
    with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write("\n".join(out) + "\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, path)


if __name__ == "__main__":
    main()
