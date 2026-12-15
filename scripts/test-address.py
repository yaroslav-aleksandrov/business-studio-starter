#!/usr/bin/env python3
"""Offline tests of hostname validation and the exact configuration transaction."""
import importlib.util
import pathlib
import tempfile
import json
import sys
sys.dont_write_bytecode = True
base = pathlib.Path(__file__).resolve().parent

def load(name, file):
    spec = importlib.util.spec_from_file_location(name, base / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

h = load("hosts", "validate-host.py")
m = load("migration", "address-config.py")
old, new = "8.8.8.8", "studio.example.org"
for bad in ("127.0.0.1", "10.1.1.1", "https://studio.example.org", "a..b", "a.b.", "a.b:443", "999.1.2.3", "a.b;id", "224.1.1.1"):
    assert not h.valid_host(bad), bad
assert h.valid_host(old) and h.valid_host(new)
h.validate(new, {old}, {old}, old)
for local, dns, ssh in [({old}, {"1.1.1.1"}, old), ({old}, {old, "1.1.1.1"}, old),
                         ({old}, set(), old), ({old}, {old}, "1.1.1.1")]:
    try: h.validate(new, local, dns, ssh)
    except ValueError: pass
    else: raise AssertionError("invalid DNS accepted")
print("PASS hostname syntax, public addresses and DNS-to-SSH binding")

with tempfile.TemporaryDirectory() as d:
    p = pathlib.Path(d)
    config, settings, app = p / "Caddyfile", p / "settings.json", p / "app.caddy"
    original = {"cliApiToken": "synthetic-only", "publicUrl": "https://" + old,
                "corsOrigins": ["https://" + old], "other": {"history": [1,2,3]}}
    config.write_text(m.render(old))
    settings.write_text(json.dumps(original))
    app.write_text("unchanged")
    config.chmod(0o600); settings.chmod(0o600)
    m.config_change(config, old, new, "check")
    m.settings_change(settings, old, new, "check")
    m.config_change(config, old, new, "stage")
    assert old + " {" in config.read_text() and new + " {" in config.read_text()
    assert "profile shortlived" in config.read_text() and "import sites/*.caddy" in config.read_text()
    assert json.loads(settings.read_text()) == original
    m.settings_change(settings, old, new, "new")
    m.config_change(config, old, new, "final")
    after = json.loads(settings.read_text())
    assert after["publicUrl"] == "https://" + new and after["corsOrigins"] == ["https://" + new]
    assert after["cliApiToken"] == original["cliApiToken"] and after["other"] == original["other"]
    assert config.read_text() == m.render(new) and app.read_text() == "unchanged"
    # Simulate failure after final route, followed by recovery.
    m.config_change(config, old, new, "rollback")
    m.settings_change(settings, old, new, "rollback")
    assert config.read_text() == m.render(old) and json.loads(settings.read_text()) == original
    m.config_change(config, old, new, "rollback")
    m.settings_change(settings, old, new, "rollback")
    config.write_text("custom configuration")
    try: m.config_change(config, old, new, "stage")
    except ValueError: pass
    else: raise AssertionError("custom configuration overwritten")
    assert config.read_text() == "custom configuration"
    assert m.host_matches({"routes": [{"match": [{"host": ["*.example.org"]}]}]}, new)
    assert not m.host_matches({"routes": [{"match": [{"host": ["app.example.net"]}]}]}, new)
print("PASS staged configuration, preservation of token and app, rollback, custom config and route collision guards")
