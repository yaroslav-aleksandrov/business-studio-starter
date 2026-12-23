#!/usr/bin/env python3
"""Validate a Studio host against the actual public interfaces; no external callbacks."""
import ipaddress
import json
import re
import socket
import subprocess
import sys

def valid_host(host):
    try:
        addr = ipaddress.IPv4Address(host)
        return addr.is_global and not addr.is_multicast and not addr.is_reserved
    except ValueError:
        return (len(host) <= 253 and "." in host and
                not re.fullmatch(r"[0-9.]+", host) and
                all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", x)
                    for x in host.split(".")))

def validate(host, local, resolved, ssh_ip=None):
    if not valid_host(host):
        raise ValueError("Некорректный публичный IPv4 или DNS-адрес (ASCII/Punycode).")
    if not resolved or not resolved <= local or not any(":" not in x for x in resolved):
        raise ValueError("DNS должен указывать только на публичные адреса этого VPS, включая IPv4. Проверьте A/AAAA и DNS only.")
    if ssh_ip and ssh_ip not in resolved:
        raise ValueError("Адрес Studio не соответствует IPv4 текущего SSH-подключения.")

def main():
    host = sys.argv[1]
    if not valid_host(host):
        raise SystemExit("Некорректный публичный IPv4 или DNS-адрес.")
    addresses = json.loads(subprocess.check_output(["ip","-j","address","show"]))
    local = {a["local"] for link in addresses for a in link.get("addr_info",[])
             if ipaddress.ip_address(a["local"]).is_global
             and not ipaddress.ip_address(a["local"]).is_multicast}
    try:
        resolved = {a[4][0] for a in socket.getaddrinfo(host,443,type=socket.SOCK_STREAM)}
        validate(host, local, resolved, sys.argv[2] if len(sys.argv)>2 else None)
    except (ValueError, socket.gaierror) as exc:
        raise SystemExit(str(exc) if isinstance(exc, ValueError) else "DNS ещё не настроен. Проверьте запись A.")
if __name__ == "__main__":
    main()
