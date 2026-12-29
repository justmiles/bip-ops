#!/usr/bin/python3
"""Usage: pty-run.py COLUMNS command [args...]

Runs a command on a new pseudo-terminal: stdin is copied to the terminal and
the terminal's output to stdout, until the command exits; the exit status is
the command's. Cubic Odyssey's server block-buffers its console output on a
pipe, but Wine treats a pty as a terminal, so its lines arrive at once.

Unlike util-linux "script", this ignores TERM, HUP and INT, and so does the
command it starts (inherited SIG_IGN; Wine keeps it): bip-stop-game TERMs every
process of the game user, and "script" reads TERM through a signalfd even when
it is ignored (it is also blocked there) and then kills the server without a
save. start.sh stops the server with the console command "quit" instead.
"""
import errno
import select
import fcntl
import os
import pty
import signal
import struct
import sys
import termios

for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
    signal.signal(sig, signal.SIG_IGN)

cols = int(sys.argv[1])
argv = sys.argv[2:]

pid, master = pty.fork()
if pid == 0:
    try:
        os.execvp(argv[0], argv)
    finally:
        os._exit(127)

fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", 50, cols, 0, 0))
# No echo of the typed commands, no CR/LF translation of the output.
attrs = termios.tcgetattr(master)
attrs[3] &= ~termios.ECHO
termios.tcsetattr(master, termios.TCSANOW, attrs)

stdin_open = True
while True:
    fds = [master] + ([0] if stdin_open else [])
    try:
        ready, _, _ = select.select(fds, [], [])
    except InterruptedError:
        continue
    if master in ready:
        try:
            data = os.read(master, 65536)
        except OSError as e:
            if e.errno == errno.EIO:  # the command closed the terminal
                break
            raise
        if not data:
            break
        os.write(1, data)
    if stdin_open and 0 in ready:
        data = os.read(0, 4096)
        if data:
            os.write(master, data)
        else:
            stdin_open = False

_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status >> 8)
