#!/usr/bin/env python3
"""Only manage the exact Studio-owned Caddyfile and two HAPI settings fields."""
import json
import os
import pathlib
import tempfile
import sys
import re
import subprocess
import fnmatch

def site(host):
    tls = """    tls {
        issuer acme https://acme-v02.api.letsencrypt.org/directory
    }
"""
    if re.fullmatch(r"[0-9.]+", host):
        tls = """    tls {
        issuer acme https://acme-v02.api.letsencrypt.org/directory {
            profile shortlived
            disable_tlsalpn_challenge
        }
    }
"""
    return f"{host} {{\n{tls}    reverse_proxy 127.0.0.1:3006\n}}\n"

def render(host, extra=None):
    return (
        "# Business Studio: keep Studio route; add application routes in sites/*.caddy.\n"
        "{\n    admin unix//run/business-studio-caddy/admin.sock|0600\n"
        f"    default_sni {host}\n    skip_install_trust\n}}\n"
        + site(host) + (site(extra) if extra else "") + "import sites/*.caddy\n"
    )

def regular_private(p):
    if p.is_symlink() or not p.is_file() or p.stat().st_uid != os.getuid() or p.stat().st_mode & 0o077:
        raise ValueError("Unexpected permissions or file type.")

def atomic_write(p, data):
    regular_private(p)
    fd, name = tempfile.mkstemp(prefix=".studio-address.", dir=p.parent)
    try:
        with os.fdopen(fd, "w") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(name, p)
        dirfd = os.open(p.parent, os.O_DIRECTORY)
        try:
            os.fsync(dirfd)
        finally:
            os.close(dirfd)
    finally:
        if os.path.exists(name):
            os.unlink(name)

def config_change(p, old, new, action):
    regular_private(p)
    current = p.read_text()
    original, staged, final = render(old), render(old, new), render(new)
    if action == "check":
        if current != original:
            raise ValueError("Caddyfile отличается от штатного; автоматическая смена запрещена. Маршруты sites/*.caddy не изменяются.")
        return
    if current not in (original, staged, final):
        raise ValueError("Caddyfile изменён сторонним процессом; не перезаписываем.")
    target = {"stage": staged, "final": final, "rollback": original}[action]
    if current != target:
        atomic_write(p, target)

def settings_change(p, old, new, action):
    regular_private(p)
    d = json.loads(p.read_text())
    if not isinstance(d.get("cliApiToken"), str) or not d["cliApiToken"]:
        raise ValueError("Missing HAPI token.")
    old_origin, new_origin = "https://" + old, "https://" + new
    actual = (d.get("publicUrl"), d.get("corsOrigins"))
    if action == "check":
        if actual != (old_origin, [old_origin]):
            raise ValueError("Нестандартные publicUrl/CORS; не меняем.")
        return
    if actual not in ((old_origin, [old_origin]), (new_origin, [new_origin])):
        raise ValueError("HAPI settings changed concurrently; refusing overwrite.")
    target = old_origin if action == "rollback" else new_origin
    if actual != (target, [target]):
        d["publicUrl"], d["corsOrigins"] = target, [target]
        atomic_write(p, json.dumps(d, indent=2) + "\n")

def host_matches(obj, host):
    if isinstance(obj, dict):
        for key, value in obj.items():
            if key == "host" and isinstance(value, list):
                if any(isinstance(v, str) and fnmatch.fnmatchcase(host.lower(), v.lower()) for v in value):
                    return True
            if host_matches(value, host):
                return True
    if isinstance(obj, list):
        return any(host_matches(v, host) for v in obj)
    return False

def main():
    old, new, action = sys.argv[1:]
    home = pathlib.Path.home()
    config = home / ".config/business-studio/caddy/Caddyfile"
    settings = home / ".hapi/settings.json"
    try:
        if action == "check":
            config_change(config, old, new, "check")
            settings_change(settings, old, new, "check")
            p = subprocess.run(["caddy", "adapt", "--config", str(config), "--adapter", "caddyfile"],
                               capture_output=True, timeout=30, check=True)
            if host_matches(json.loads(p.stdout), new):
                raise ValueError("Новый адрес уже используется маршрутом Caddy; не меняем приложения.")
        elif action in ("stage", "final", "rollback"):
            config_change(config, old, new, action)
        elif action in ("settings-new", "settings-old"):
            settings_change(settings, old, new, "rollback" if action == "settings-old" else "new")
        else:
            raise ValueError("Unknown action.")
    except ValueError as exc:
        # Never print arbitrary JSON decoding exception strings or config content.
        if type(exc) is ValueError:
            print(str(exc), file=sys.stderr)
        else:
            print("Unexpected configuration format.", file=sys.stderr)
        sys.exit(1)
    except Exception:
        raise SystemExit("Не удалось безопасно проверить или изменить конфигурацию; подробности скрыты.")
if __name__ == "__main__":
    main()
