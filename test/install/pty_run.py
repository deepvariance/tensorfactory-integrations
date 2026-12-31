"""Run a command on a real terminal (a pty) and type key presses into it.

Usage: python3 pty_run.py <keys file> <screen file> -- <command...>
The keys are sent one byte at a time after a short pause; what the command draws on the terminal goes to the screen
file. The terminal is 24 rows by PTY_COLS columns (80 when unset). PTY_AHEAD is typed all at once before anything is
asked, as the rest of a paste is; the keys then wait for the text PTY_WAIT on the screen. When the text PTY_CLOSE is there,
the terminal is closed as a window is: the shell in it tells all it started (HUP), and the system does so again. Exits with
the command's status (124 after 60 seconds).
"""
import fcntl
import os
import pty
import select
import signal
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
os.write(fd, os.environ.get("PTY_AHEAD", "").encode())
wait_for, seen = os.environ.get("PTY_WAIT", "").encode(), b""
close_at, closed = os.environ.get("PTY_CLOSE", "").encode(), False
with open(screen_file, "wb") as screen:
    start, sent, nxt = time.monotonic(), 0, time.monotonic() + 0.5
    status = None
    while status is None:
        if time.monotonic() - start > 60:
            os.killpg(pid, 9)  # the child leads its own session: this ends everything it started
            os.waitpid(pid, 0)
            status = 124
            break
        if wait_for not in seen:
            nxt = time.monotonic() + 0.3
        if sent < len(keys) and time.monotonic() >= nxt:
            try:
                os.write(fd, keys[sent:sent + 1])
            except OSError:  # the command has closed the terminal: no more keys to send
                sent = len(keys)
            sent, nxt = min(sent + 1, len(keys)), time.monotonic() + 0.15
        if close_at and close_at in seen and not closed:
            os.close(fd)
            closed, sent = True, len(keys)
            for _ in range(4):
                try:
                    os.killpg(pid, signal.SIGHUP)
                except OSError:  # it has ended
                    break
                time.sleep(0.02)
        if closed:
            time.sleep(0.05)
        elif select.select([fd], [], [], 0.05)[0]:
            try:
                drawn = os.read(fd, 4096)
                screen.write(drawn)
                seen += drawn
            except OSError:
                pass
        done, st = os.waitpid(pid, os.WNOHANG)
        if done:
            status = os.waitstatus_to_exitcode(st) if hasattr(os, "waitstatus_to_exitcode") else st >> 8
sys.exit(status)
