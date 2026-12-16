"""Run a command on a real terminal (a pty) and type key presses into it.

Usage: python3 pty_run.py <keys file> <screen file> -- <command...>
The keys are sent one byte at a time after a short pause; what the command draws on the terminal goes to the screen
file. The terminal is 24 rows by PTY_COLS columns (80 when unset). Exits with the command's status (124 after 60
seconds).
"""
import fcntl
import os
import pty
import select
import struct
import sys
import termios
import time

keys_file, screen_file, _, *cmd = sys.argv[1:]
with open(keys_file, "rb") as f:
    keys = f.read()
pid, fd = pty.fork()
if pid == 0:
    fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 24, int(os.environ.get("PTY_COLS", "80")), 0, 0))
    os.execvp(cmd[0], cmd)
with open(screen_file, "wb") as screen:
    start, sent, nxt = time.monotonic(), 0, time.monotonic() + 0.5
    status = None
    while status is None:
        if time.monotonic() - start > 60:
            os.killpg(pid, 9)  # the child leads its own session: this ends everything it started
            os.waitpid(pid, 0)
            status = 124
            break
        if sent < len(keys) and time.monotonic() >= nxt:
            try:
                os.write(fd, keys[sent:sent + 1])
            except OSError:  # the command has closed the terminal: no more keys to send
                sent = len(keys)
            sent, nxt = min(sent + 1, len(keys)), time.monotonic() + 0.15
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try:
                screen.write(os.read(fd, 4096))
            except OSError:
                pass
        done, st = os.waitpid(pid, os.WNOHANG)
        if done:
            status = os.waitstatus_to_exitcode(st) if hasattr(os, "waitstatus_to_exitcode") else st >> 8
sys.exit(status)
