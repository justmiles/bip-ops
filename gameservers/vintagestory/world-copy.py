#!/usr/bin/env python3
# Vintage Story world (.vcdbs, SQLite in WAL mode) helper for start.sh.
#
#   world-copy.py copy <live.vcdbs> <dest>   consistent copy of the live world with
#                                            SQLite's online backup API (a read
#                                            transaction: the running server keeps
#                                            writing), then a quick_check of the copy
#   world-copy.py check <file.vcdbs>         integrity_check of a stopped/copied world
#
# Exit status 0 means the copy/check is good.
import sqlite3
import sys


def check(path, full=True):
    # immutable=1: read without locks or a -shm file, so a backup copy is never changed.
    con = sqlite3.connect("file:%s?immutable=1" % path, uri=True)
    try:
        pragma = "integrity_check" if full else "quick_check"
        result = con.execute("pragma %s" % pragma).fetchone()[0]
        tables = {r[0] for r in con.execute("select name from sqlite_master where type = 'table'")}
    finally:
        con.close()
    if result != "ok":
        print("world-copy: %s: %s" % (path, result), file=sys.stderr)
        return False
    if not {"chunk", "gamedata"} <= tables:
        print("world-copy: %s: not a Vintage Story world" % path, file=sys.stderr)
        return False
    return True


def copy(src, dst):
    source = sqlite3.connect("file:%s?mode=ro" % src, uri=True, timeout=30)
    dest = sqlite3.connect(dst)
    try:
        source.backup(dest)
    finally:
        dest.close()
        source.close()
    return check(dst, full=False)


def main():
    try:
        if len(sys.argv) == 4 and sys.argv[1] == "copy":
            ok = copy(sys.argv[2], sys.argv[3])
        elif len(sys.argv) == 3 and sys.argv[1] == "check":
            ok = check(sys.argv[2])
        else:
            print("usage: world-copy.py copy <src> <dst> | check <file>", file=sys.stderr)
            return 2
    except sqlite3.Error as err:
        print("world-copy: %s" % err, file=sys.stderr)
        return 1
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
