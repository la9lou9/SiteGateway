#!/usr/bin/env python3
"""Create (idempotently) the OPNsense DNAT rule that publishes the VIP.

OPNsense 26.7 moved NAT to the MVC UI (/ui/firewall/d_nat). This script logs
into the GUI, reads the session CSRF token, checks /api/firewall/d_nat/
search_rule/, adds the rule if missing and applies the firewall.

  ./opnsense-dnat.py --gui https://127.0.0.1:8443 --password '<OPNsense-root-password>'
  ./opnsense-dnat.py --gui https://127.0.0.1:8443 --password ... \
      --interface wan --wan-port 80 --target 10.0.2.100 --target-port 80

The GUI must be reachable (for Site A: `vagrant ssh sitea-web -- -L 8443:10.0.2.1:443`).
"""
import argparse
import os
import http.cookiejar
import json
import re
import ssl
import sys
import urllib.parse
import urllib.request

DESCR = "SiteGateway: publish VIP on WAN"


class Gui:
    def __init__(self, base):
        self.base = base.rstrip("/")
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        self.jar = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self.jar),
            urllib.request.HTTPSHandler(context=ctx),
        )
        self.token = None

    def request(self, method, path, data=None, json_body=None, headers=None):
        url = self.base + path
        hdrs = dict(headers or {})
        body = None
        if json_body is not None:
            body = json.dumps(json_body).encode()
            hdrs["Content-Type"] = "application/json"
        elif data is not None:
            body = urllib.parse.urlencode(data).encode()
        req = urllib.request.Request(url, data=body, headers=hdrs, method=method)
        with self.opener.open(req, timeout=20) as resp:
            return resp.read().decode(errors="replace")

    def login(self, user, password):
        html = self.request("GET", "/")
        m = re.search(r'name="([A-Za-z0-9]{16,})" value="([^"]+)"[^>]*autocomplete="new-password"', html)
        if not m:
            if "usernamefld" in html:
                sys.exit("login form not understood")
            return  # already logged in
        field, token = m.groups()
        self.request("POST", "/", data={
            "usernamefld": user, "passwordfld": password,
            field: token, "login": "Login",
        })
        page = self.request("GET", "/ui/firewall/d_nat")
        m = re.search(r'X-CSRFToken",\s*"([^"]+)"', page)
        if not m:
            sys.exit("login failed (no dashboard/CSRF token)")
        self.token = m.group(1)

    def api(self, method, path, payload=None):
        headers = {"X-CSRFToken": self.token, "Referer": self.base + "/ui/firewall/d_nat"}
        return self.request(method, path, json_body=payload, headers=headers)

    def rules(self):
        return json.loads(self.request("GET", "/api/firewall/d_nat/search_rule/")).get("rows", [])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gui", default="https://127.0.0.1:8443")
    ap.add_argument("--user", default="root")
    ap.add_argument("--password", default=os.environ.get("OPNSENSE_PASSWORD"))
    ap.add_argument("--interface", default="wan")
    ap.add_argument("--wan-port", default="80")
    ap.add_argument("--target", default="10.0.2.100")
    ap.add_argument("--target-port", default="80")
    ap.add_argument("--descr", default=DESCR)
    args = ap.parse_args()
    if not args.password:
        ap.error("provide --password or set OPNSENSE_PASSWORD")

    g = Gui(args.gui)
    g.login(args.user, args.password)

    if any(r.get("descr") == args.descr for r in g.rules()):
        print(f"rule already present: {args.descr}")
    else:
        rule = {"rule": {
            "interface": args.interface,
            "ipprotocol": "inet",
            "protocol": "tcp",
            "source": {"network": "any"},
            "destination": {"network": "wanip", "port": args.wan_port},
            "target": args.target,
            "local-port": args.target_port,
            "pass": "pass",
            "descr": args.descr,
            "log": "0",
        }}
        print(g.api("POST", "/api/firewall/d_nat/add_rule/", rule))

    print(g.api("POST", "/api/firewall/d_nat/apply", {}))
    print(f"published: {args.interface} {args.wan_port} -> {args.target}:{args.target_port}")


if __name__ == "__main__":
    main()
