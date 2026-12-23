#!/usr/bin/env python3
"""Configure the OPNsense serial console: interfaces em0/em1, LAN/WAN IPs, root password.

The VM must be running and still on the factory console menu. The script is
intentionally verbose: it prints the console transcript, so a changed prompt in
a future OPNsense release is easy to follow up with ./console.py.
"""
import argparse
import os
import re
import socket
import sys
import time

DEFAULT_SOCK = "/tmp/opnsense-a-console.sock"


class Console:
    def __init__(self, path, connect_timeout=60):
        deadline = time.time() + connect_timeout
        while True:
            try:
                self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                self.sock.connect(path)
                break
            except OSError as exc:
                if time.time() >= deadline:
                    sys.exit(f"cannot connect to {path}: {exc}\nIs the VM running?")
                time.sleep(1)
        self.buf = ""
        self.transcript = ""

    def _pump(self, timeout):
        self.sock.settimeout(timeout)
        try:
            data = self.sock.recv(4096)
        except socket.timeout:
            return False
        if not data:
            raise EOFError("serial console closed")
        text = data.decode(errors="replace")
        self.buf += text
        self.transcript += text
        return True

    def expect(self, pattern, timeout=60, optional=False):
        rx = re.compile(pattern, re.IGNORECASE | re.DOTALL)
        deadline = time.time() + timeout
        while True:
            match = rx.search(self.buf)
            if match:
                self.buf = ""
                return match.group(0)
            if time.time() >= deadline:
                if optional:
                    return None
                sys.stderr.write("\n--- console transcript (tail) ---\n")
                sys.stderr.write(self.transcript[-4000:])
                sys.stderr.write("\n--------------------------------\n")
                sys.exit(f"timeout waiting for {pattern!r}\nUse ./console.py to finish by hand.")
            self._pump(0.5)

    def expect_any(self, patterns, timeout=60):
        rx = re.compile("|".join(f"(?:{p})" for p in patterns), re.IGNORECASE | re.DOTALL)
        deadline = time.time() + timeout
        while True:
            match = rx.search(self.buf)
            if match:
                self.buf = ""
                return match.group(0)
            if time.time() >= deadline:
                sys.stderr.write("\n--- console transcript (tail) ---\n")
                sys.stderr.write(self.transcript[-4000:])
                sys.stderr.write("\n--------------------------------\n")
                sys.exit(f"timeout waiting for {patterns!r}")
            self._pump(0.5)

    def send(self, text, delay=0.6):
        self.sock.sendall(text.encode())
        time.sleep(delay)
        self._pump(0.3)


def step(msg):
    print(f"== {msg}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--socket", default=DEFAULT_SOCK)
    ap.add_argument("--lan", default="10.0.2.1")
    ap.add_argument("--wan", default="192.168.0.11")
    ap.add_argument("--prefix", type=int, default=24)
    ap.add_argument("--gateway", default="192.168.0.1")
    ap.add_argument("--password", default=os.environ.get("OPNSENSE_PASSWORD"))
    ap.add_argument("--wan-iface", default="em0")
    ap.add_argument("--lan-iface", default="em1")
    args = ap.parse_args()
    if not args.password:
        ap.error("provide --password or set OPNSENSE_PASSWORD")

    c = Console(args.socket)

    # The console may have booted without a client attached: a newline redraws the menu.
    step("attach to the console and wait for the menu")
    c.send("\n", 1.0)
    first = c.expect_any([r"Enter an option", r"login:"], timeout=180)
    if first.lower().startswith("login"):
        step("login prompt: log in as root with the factory password")
        c.send("root\r")
        c.expect(r"Password", 10)
        c.send("opnsense\r")
        c.expect(r"Enter an option", 30)

    step("option 1: assign WAN=em0, LAN=em1 (no LAGG, no VLAN)")
    c.send("1")
    if c.expect(r"LAGGs", 15, optional=True):
        c.send("n")
    if c.expect(r"VLANs", 15, optional=True):
        c.send("n")
    c.expect(r"WAN interface name", 20)
    c.send(args.wan_iface)
    c.expect(r"LAN interface name", 20)
    c.send(args.lan_iface)
    if c.expect(r"Optional\s*1 interface", 5, optional=True):
        c.send("\n")
    if c.expect(r"proceed", 15, optional=True):
        c.send("y")
    c.expect(r"Enter an option", 60)

    step(f"option 2: LAN address {args.lan}/{args.prefix} (static, no DHCP server)")
    c.send("2")
    c.expect(r"Enter an option", 20)          # interface chooser
    c.send("2")                               # 2 = LAN
    c.expect(r"DHCP\? \[y/N\]", 20)
    c.send("n")
    c.expect(r"new LAN IPv4 address", 20)
    c.send(args.lan)
    c.expect(r"subnet bit count", 20)
    c.send(str(args.prefix))
    if c.expect(r"upstream gateway", 3, optional=True):
        c.send("\n")
    if c.expect(r"DHCP6", 10, optional=True):
        c.send("n")
    if c.expect(r"DHCP server", 10, optional=True):
        c.send("n")
    if c.expect(r"web GUI protocol", 5, optional=True):
        c.send("n")
    if c.expect(r"self-signed", 5, optional=True):
        c.send("y")
    c.expect(r"Enter an option", 60)

    step(f"option 2: WAN address {args.wan}/{args.prefix} via {args.gateway}")
    c.send("2")
    c.expect(r"Enter an option", 20)          # interface chooser
    c.send("1")                               # 1 = WAN
    c.expect(r"DHCP\? \[y/N\]", 20)
    c.send("n")
    c.expect(r"new WAN IPv4 address", 20)
    c.send(args.wan)
    c.expect(r"subnet bit count", 20)
    c.send(str(args.prefix))
    c.expect(r"upstream gateway", 20)
    c.send(args.gateway)
    if c.expect(r"DHCP6", 10, optional=True):
        c.send("n")
    if c.expect(r"web GUI protocol", 5, optional=True):
        c.send("n")
    if c.expect(r"self-signed", 5, optional=True):
        c.send("y")
    c.expect(r"Enter an option", 60)

    step("option 3: set the root password")
    c.send("3")
    c.expect(r"Enter new password", 20)
    c.send(args.password)
    c.expect(r"[Rr]e-?type", 20)
    c.send(args.password)
    c.expect(r"Enter an option", 30)

    step("done")
    print(f"\nLAN {args.lan}/{args.prefix}   WAN {args.wan}/{args.prefix} gw {args.gateway}")
    print(f"GUI: https://{args.lan}/  (root / {args.password})")
    print("\n--- last console output ---")
    print(c.transcript[-1500:])


if __name__ == "__main__":
    main()
