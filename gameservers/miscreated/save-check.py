#!/usr/bin/env python3
# save-check.py <copy of miscreated.db>: exit 0 when the copy opens and passes
# SQLite's integrity check. Only ever run on a COPY: opening the file rolls back
# an unfinished transaction left in a copied journal (as after a crash), and
# Linux SQLite cannot see the locks the server takes under Wine.
import sqlite3
import sys

try:
    con = sqlite3.connect(sys.argv[1], timeout=1)
    ok = con.execute("pragma integrity_check").fetchone()[0] == "ok"
    tables = con.execute("select count(*) from sqlite_master where type = 'table'").fetchone()[0]
    con.close()
except sqlite3.Error as err:
    print("save-check: %s: %s" % (sys.argv[1], err), file=sys.stderr)
    sys.exit(1)
if not ok or tables == 0:
    print("save-check: %s: integrity check failed or no tables" % sys.argv[1], file=sys.stderr)
    sys.exit(1)
