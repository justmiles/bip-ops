#!/usr/bin/env python3
# Luanti world database (SQLite) helper for start.sh.
#
#   luanti-db.py copy <live.sqlite> <dest>     consistent copy of a live database with
#                                              SQLite's online backup API (the running
#                                              server keeps writing), then a quick_check
#   luanti-db.py check <file.sqlite>           integrity_check of a stopped/copied database
#   luanti-db.py set-admin <auth.sqlite> <name>
#                                              create or update the account <name> with the
#                                              password from $LUANTI_ADMIN_PASSWORD (read
#                                              from the environment, never from argv), as
#                                              an SRP verifier the way the engine stores it;
#                                              a new account gets the engine's default_privs
#   luanti-db.py wal <file.sqlite>             put an existing database in WAL mode, with the
#                                              server stopped. The engine never sets a journal
#                                              mode, so it keeps WAL; then a copy (a reader)
#                                              never blocks the server's writes. Never create
#                                              the file: the engine makes its tables only when
#                                              the file does not exist yet
#   luanti-db.py reset-privs <auth.sqlite> <name>
#                                              set an existing account's privileges back to
#                                              default_privs (an admin name that was removed:
#                                              the engine stores the admin's privileges)
#
# Exit status 0 means the copy/check/update is good.
import base64
import hashlib
import os
import secrets
import sqlite3
import sys

# SRP group 2048 (RFC 5054), as in the engine's src/util/srp.cpp.
N_HEX = (
    "AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050A37329CBB4A099ED8193E0757767A13DD52312AB4B03310D"
    "CD7F48A9DA04FD50E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B855F97993EC975EEAA80D740ADBF4FF74"
    "7359D041D5C33EA71D281E446B14773BCA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748544523B524B0D57D"
    "5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6"
    "94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73"
)
G = 2
# The engine's default for the default_privs setting (BipOps does not change it).
DEFAULT_PRIVS = ("interact", "shout")


def srp_verifier(name, password):
    # Same as gen_srp_v(): lowercase name, 16-byte salt, x = H(salt | H(name ":" password)),
    # v = g^x mod N, stored as "#1#<b64 salt>#<b64 v>".
    salt = secrets.token_bytes(16)
    inner = hashlib.sha256(name.lower().encode() + b":" + password).digest()
    x = int.from_bytes(hashlib.sha256(salt + inner).digest(), "big")
    v = pow(G, x, int(N_HEX, 16))
    vb = v.to_bytes((v.bit_length() + 7) // 8, "big")
    return "#1#%s#%s" % (base64.b64encode(salt).decode(), base64.b64encode(vb).decode())


SCHEMA = (
    # The engine's own schema (src/database/database-sqlite3.cpp), so a new world can hold the
    # account before the server first opens it.
    "CREATE TABLE IF NOT EXISTS `auth` (`id` INTEGER PRIMARY KEY AUTOINCREMENT,"
    "`name` TEXT UNIQUE NOT NULL,`password` TEXT NOT NULL,`last_login` INTEGER NOT NULL DEFAULT 0);",
    "CREATE TABLE IF NOT EXISTS `user_privileges` (`id` INTEGER,`privilege` TEXT,"
    "PRIMARY KEY (id, privilege)CONSTRAINT fk_id FOREIGN KEY (id) REFERENCES auth (id) ON DELETE CASCADE);",
)


def set_default_privs(con, account_id):
    con.execute("DELETE FROM user_privileges WHERE id = ?", (account_id,))
    con.executemany("INSERT INTO user_privileges (id, privilege) VALUES (?, ?)",
                    [(account_id, p) for p in DEFAULT_PRIVS])


def reset_privs(path, name):
    if not os.path.exists(path):
        return True
    con = sqlite3.connect(path, timeout=30)
    try:
        row = con.execute("SELECT id FROM auth WHERE lower(name) = lower(?)", (name,)).fetchone()
        if row:
            set_default_privs(con, row[0])
            con.commit()
    finally:
        con.close()
    return True


def set_admin(path, name):
    password = os.environ.get("LUANTI_ADMIN_PASSWORD", "").encode()
    if not password:
        print("luanti-db: LUANTI_ADMIN_PASSWORD is empty", file=sys.stderr)
        return False
    con = sqlite3.connect(path, timeout=30)
    try:
        for statement in SCHEMA:
            con.execute(statement)
        verifier = srp_verifier(name, password)
        # Names are unique without regard to case for the engine's checks; match it.
        row = con.execute("SELECT id FROM auth WHERE lower(name) = lower(?)", (name,)).fetchone()
        if row:
            con.execute("UPDATE auth SET name = ?, password = ? WHERE id = ?", (name, verifier, row[0]))
        else:
            cur = con.execute("INSERT INTO auth (name, password, last_login) VALUES (?, ?, 0)", (name, verifier))
            set_default_privs(con, cur.lastrowid)
        con.commit()
    finally:
        con.close()
    return True


def wal(path):
    con = sqlite3.connect("file:%s?mode=rw" % path, uri=True, timeout=30)
    try:
        mode = con.execute("PRAGMA journal_mode=WAL").fetchone()[0]
    finally:
        con.close()
    if mode.lower() != "wal":
        print("luanti-db: %s: journal mode is %s, not wal" % (path, mode), file=sys.stderr)
        return False
    return True


def check(path, full=True):
    # immutable=1: read without locks or a journal, so a backup copy is never changed.
    con = sqlite3.connect("file:%s?immutable=1" % path, uri=True)
    try:
        pragma = "integrity_check" if full else "quick_check"
        result = con.execute("pragma %s" % pragma).fetchone()[0]
    finally:
        con.close()
    if result != "ok":
        print("luanti-db: %s: %s" % (path, result), file=sys.stderr)
        return False
    return True


# A database still in rollback-journal mode (a new world's first session) blocks the server's
# commits while it is copied, and the engine gives up after 3 s: copy only small ones.
MAX_ROLLBACK_COPY = 64 * 1024 * 1024


def is_wal(path):
    with open(path, "rb") as f:
        header = f.read(20)
    return len(header) == 20 and header[18] == 2 and header[19] == 2


def copy(src, dst):
    if not is_wal(src) and os.path.getsize(src) > MAX_ROLLBACK_COPY:
        print("luanti-db: %s is not in WAL mode yet and too big to copy safely; skipped until the next start"
              % src, file=sys.stderr)
        return False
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
        elif len(sys.argv) == 4 and sys.argv[1] == "set-admin":
            ok = set_admin(sys.argv[2], sys.argv[3])
        elif len(sys.argv) == 3 and sys.argv[1] == "wal":
            ok = wal(sys.argv[2])
        elif len(sys.argv) == 4 and sys.argv[1] == "reset-privs":
            ok = reset_privs(sys.argv[2], sys.argv[3])
        else:
            print("usage: luanti-db.py copy <src> <dst> | check <file> | wal <file> | set-admin|reset-privs <auth.sqlite> <name>",
                  file=sys.stderr)
            return 2
    except sqlite3.Error as err:
        print("luanti-db: %s" % err, file=sys.stderr)
        return 1
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
