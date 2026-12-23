#!/usr/bin/env python3
"""Read (and optionally send) the OPNsense serial console for N seconds.

  ./serial-read.py [socket] [seconds] [text-with-\\r\\n-escapes]
"""
import socket
import sys
import time

DEFAULT = "/tmp/opnsense-a-console.sock"

path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 8
payload = sys.argv[3].encode().decode("unicode_escape") if len(sys.argv) > 3 else ""

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(path)
if payload:
    s.sendall(payload.encode())
s.settimeout(0.5)
out = b""
end = time.time() + seconds
while time.time() < end:
    try:
        data = s.recv(65536)
    except socket.timeout:
        continue
    if not data:
        break
    out += data
sys.stdout.write(out.decode(errors="replace"))
