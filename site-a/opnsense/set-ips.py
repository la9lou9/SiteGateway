#!/usr/bin/env python3
"""Set the LAN and WAN IPv4 addresses on an installed OPNsense (console menu option 2).

Assumes the installed system is at the login prompt or the console menu, with
interfaces already assigned: WAN=em0 (bridged), LAN=em1 (internal).

  ./set-ips.py --lan 10.0.2.1 --wan 192.168.0.11 --gateway 192.168.0.1
  ./set-ips.py --socket /tmp/opnsense-b-console.sock --lan 10.15.15.1 --wan 192.168.0.50
"""
import argparse
import os
import re
import socket
import sys
import time

DEFAULT_SOCK = "/tmp/opnsense-a-console.sock"


class Console:
    def __init__(self, path, connect_timeout=30):
        deadline = time.time() + connect_timeout
        while True:
            try:
                self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.sock.connect(path)
                break
            except OSError as exc:
                if time.time() >= deadline:
                    sys.exit(f"cannot connect to {path}: {exc}")
                time.sleep(1)
        self.buf = ""
        self.transcript = ""

    def _pump(self, timeout=0.5):
        self.sock.settimeout(timeout)
        try:
            data = self.sock.recv(4096)
        except socket.timeout:
            return
        if not data:
            raise EOFError("console closed")
        text = data.decode(errors="replace")
        self.buf += text
        self.transcript += text

    def expect(self, pattern, timeout=30, optional=False):
        rx = re.compile(pattern, re.IGNORECASE | re.DOTALL)
        deadline = time.time() + timeout
        while True:
            m = rx.search(self.buf)
            if m:
                self.buf = ""
                return m.group(0)
            if time.time() >= deadline:
                if optional:
                    return None
                sys.stderr.write(self.transcript[-3000:])
                sys.exit(f"timeout waiting for {pattern!r} (use console.py)")
            self._pump()

    def expect_any(self, patterns, timeout=60):
        rx = re.compile("|".join(f"(?:{p})" for p in patterns), re.IGNORECASE | re.DOTALL)
        deadline = time.time() + timeout
        while True:
            m = rx.search(self.buf)
            if m:
                self.buf = ""
                return m.group(0)
            if time.time() >= deadline:
                sys.stderr.write(self.transcript[-3000:])
                sys.exit(f"timeout waiting for {patterns!r}")
            self._pump()

    def send(self, text, delay=0.5):
        self.sock.sendall(text.encode())
        time.sleep(delay)
        self._pump(0.3)


def after_ipv4(c, gateway=False):
    """Answer the prompts that follow an address on the installed console."""
    if gateway:
        c.expect(r"upstream gateway", 20)
        c.send(gateway + "\r")
        if c.expect(r"use it as the default IPv4 gateway", 8, optional=True):
            c.send("y\r")
        if c.expect(r"use the gateway as the IPv4 name server", 10, optional=True):
            c.send("n\r")
        if c.expect(r"IPv4 name server", 10, optional=True):
            c.send("\r")
    else:
        if c.expect(r"upstream gateway", 5, optional=True):
            c.send("\r")
    # OPNsense 26.7 asks IPv6 tracking, then DHCP6, then a static IPv6 address.
    if c.expect(r"IPv6 address .* via WAN tracking", 8, optional=True):
        c.send("n\r")
    if c.expect(r"DHCP6", 8, optional=True):
        c.send("n\r")
    if c.expect(r"new (LAN|WAN) IPv6 address", 8, optional=True):
        c.send("\r")
    if c.expect(r"DHCP server", 8, optional=True):
        c.send("n\r")
    if c.expect(r"web GUI protocol", 8, optional=True):
        c.send("n\r")
    if c.expect(r"self-signed", 8, optional=True):
        c.send("y\r")
    if c.expect(r"Restore web GUI access defaults", 8, optional=True):
        c.send("y\r")
    c.expect(r"Enter an option", 60)


def set_ip(c, choice, ip, prefix, gateway=None):
    """choice: 1 = LAN, 2 = WAN (installed console numbering)."""
    c.send("2\r")
    c.expect(r"number of the interface", 20)
    c.send(str(choice) + "\r")
    c.expect(r"DHCP\? \[[Yy]/[Nn]\]", 20)
    c.send("n\r")
    c.expect(r"new (LAN|WAN) IPv4 address", 20)
    c.send(ip + "\r")
    c.expect(r"subnet bit count", 20)
    c.send(str(prefix) + "\r")
    after_ipv4(c, gateway)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--socket", default=DEFAULT_SOCK)
    ap.add_argument("--lan", default="10.0.2.1")
    ap.add_argument("--wan", default="192.168.0.11")
    ap.add_argument("--lan-prefix", type=int, default=24)
    ap.add_argument("--wan-prefix", type=int, default=24)
    ap.add_argument("--gateway", default="192.168.0.1")
    ap.add_argument("--password", default=os.environ.get("OPNSENSE_PASSWORD"), help="root password if the console is at login (or set OPNSENSE_PASSWORD)")
    args = ap.parse_args()

    c = Console(args.socket)
    c.send("\r", 1.0)
    first = c.expect_any([r"login:", r"Enter an option"], 30)
    if first.lower().startswith("login"):
        if not args.password:
            ap.error("provide --password or set OPNSENSE_PASSWORD")
        c.send("root\r")
        c.expect(r"Password", 10)
        c.send(args.password + "\r")
        c.expect(r"Enter an option", 30)

    print(f"== LAN {args.lan}/{args.lan_prefix}")
    set_ip(c, 1, args.lan, args.lan_prefix)
    print(f"== WAN {args.wan}/{args.wan_prefix} via {args.gateway}")
    set_ip(c, 2, args.wan, args.wan_prefix, gateway=args.gateway)
    print("\nDone. Console tail:")
    print(c.transcript[-1000:])


if __name__ == "__main__":
    main()
