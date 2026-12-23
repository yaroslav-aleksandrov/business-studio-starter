#!/usr/bin/env python3
"""Check trusted TLS and optionally authenticate; pin connection to local server IP."""
import http.client
import json
import pathlib
import socket
import ssl
import sys

host, ip, mode = sys.argv[1:]
ctx = ssl.create_default_context()

class PinnedHTTPS(http.client.HTTPSConnection):
    def connect(self):
        raw = socket.create_connection((ip, self.port), self.timeout)
        try:
            self.sock = ctx.wrap_socket(raw, server_hostname=self.host)
        except Exception:
            raw.close()
            raise

def req(method, path, body=None, headers=None):
    c = PinnedHTTPS(host, timeout=5, context=ctx)
    try:
        c.request(method, path, body, headers or {})
        r = c.getresponse()
        return r.status, r.read(2*1024*1024)
    finally:
        c.close()

try:
    c = PinnedHTTPS(host, timeout=5, context=ctx)
    c.connect()
    issuer = dict(x for group in c.sock.getpeercert()["issuer"] for x in group)
    c.close()
    if issuer.get("organizationName") != "Let's Encrypt":
        raise RuntimeError()
    c = http.client.HTTPConnection(ip, timeout=5)
    c.request("GET", "/", headers={"Host": host})
    r = c.getresponse()
    if r.status not in (301,302,307,308) or r.getheader("Location") != "https://" + host + "/":
        raise RuntimeError()
    c.close()
    if req("GET","/health")[0] != 200 or req("GET","/api/machines")[0] != 401:
        raise RuntimeError()
    if mode == "auth":
        token = json.loads((pathlib.Path.home()/".hapi/settings.json").read_text())["cliApiToken"]
        status, data = req("POST","/api/auth",json.dumps({"accessToken":token}),
                           {"Content-Type":"application/json","Origin":"https://"+host})
        if status != 200:
            raise RuntimeError()
        jwt = json.loads(data)["token"]
        status, data = req("GET","/api/machines",headers={"Authorization":"Bearer "+jwt,"Origin":"https://"+host})
        if status != 200 or not json.loads(data)["machines"]:
            raise RuntimeError()
    print("PASS trusted HTTPS, redirect, anonymous access denied" + (", authentication and Runner" if mode == "auth" else ""))
except Exception:
    raise SystemExit("HTTPS/API check not ready (details hidden).")
