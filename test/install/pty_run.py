"""Run a command on a real terminal (a pty) and type key presses into it.

Usage: python3 pty_run.py <keys file> <screen file> -- <command...>
The keys are sent one byte at a time after a short pause; what the command draws on the terminal goes to the screen
file. Exits with the command's status (124 after 60 seconds).
"""
import os
import pty
import select
import sys
import time

keys_file, screen_file, _, *cmd = sys.argv[1:]
keys = open(keys_file, "rb").read()
pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)
screen = open(screen_file, "wb")
start, sent, nxt = time.monotonic(), 0, time.monotonic() + 0.5
status = None
while status is None:
    if time.monotonic() - start > 60:
        os.kill(pid, 9)
        status = 124
        break
    if sent < len(keys) and time.monotonic() >= nxt:
        os.write(fd, keys[sent:sent + 1])
        sent, nxt = sent + 1, time.monotonic() + 0.15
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
