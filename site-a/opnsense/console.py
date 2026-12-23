#!/usr/bin/env python3
"""Interactive serial console for the OPNsense VM (Ctrl-] to quit)."""
import os
import select
import socket
import sys
import termios
import time
import tty

DEFAULT = "/tmp/opnsense-a-console.sock"


def connect(path, timeout=30):
    deadline = time.time() + timeout
    while True:
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.connect(path)
            return s
        except (FileNotFoundError, ConnectionRefusedError, OSError) as exc:
            if time.time() >= deadline:
                sys.exit(f"cannot connect to {path}: {exc}\nIs the VM running?")
            time.sleep(1)


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    s = connect(path)
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    try:
        tty.setraw(fd)
        while True:
            r, _, _ = select.select([s, sys.stdin], [], [], 1.0)
            if s in r:
                data = s.recv(4096)
                if not data:
                    break
                os.write(sys.stdout.fileno(), data)
            if sys.stdin in r:
                data = os.read(fd, 1024)
                if not data or data == b"\x1d":  # Ctrl-]
                    break
                s.sendall(data)
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        s.close()


if __name__ == "__main__":
    main()
