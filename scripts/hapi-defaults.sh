#!/usr/bin/env bash
# HAPI 0.37.3: inspect or apply agreed Hub defaults via native owner API.
set -Eeuo pipefail
umask 077
die() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $# == 1 ]] || die 'Запустите от root с --check или --apply.'
case "$1" in --check|--apply) ;; *) die 'Неизвестный режим.' ;; esac
[[ -f /var/lib/business-studio/developer-created && $(id -Gn developer) == developer && $(id -u developer) != 0 ]] || die 'Сначала настройте developer.'
cd /
[[ $(ss -H -ltn 'sport = :3006' | awk '{print $4}') == 127.0.0.1:3006 ]] || die 'Ожидается локальный HAPI Hub на 127.0.0.1:3006.'
as_dev() {
  runuser -u developer -- env -i HOME=/home/developer USER=developer LOGNAME=developer LANG=C.UTF-8 PATH=/opt/business-node/24.24.0/bin:/home/developer/.local/bin:/usr/bin:/bin "$@"
}
[[ $(as_dev hapi --version) == *0.37.3* ]] || die 'Этот этап проверен по исходникам HAPI 0.37.3; другая версия требует сверки.'
as_dev python3 - "$1" <<'PY'
import json
import os
import pathlib
import sys
import urllib.request
import urllib.error

base = "http://127.0.0.1:3006"
opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
jwt = None

def request(path, method="GET", body=None):
    headers = {"Content-Type": "application/json"}
    if jwt is not None:
        headers["Authorization"] = "Bearer " + jwt
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, headers=headers, method=method)
    try:
        with opener.open(req, timeout=10) as response:
            result = json.load(response)
    except urllib.error.HTTPError as error:
        raise SystemExit(f"HAPI {method} {path}: HTTP {error.code}; тело ответа скрыто.") from None
    except Exception:
        raise SystemExit(f"HAPI {method} {path}: ошибка соединения или ответа.") from None
    if not isinstance(result, dict):
        raise SystemExit("Неожиданный формат ответа HAPI.")
    return result

p = pathlib.Path.home() / ".hapi/settings.json"
if p.is_symlink() or not p.is_file() or p.stat().st_uid != os.getuid() or p.stat().st_mode & 0o077:
    raise SystemExit("Некорректные права HAPI settings.json.")
try:
    token = json.loads(p.read_text())["cliApiToken"]
    if not isinstance(token, str) or not token:
        raise ValueError()
except Exception:
    raise SystemExit("Не удалось прочитать локальный токен HAPI.") from None
jwt = request("/api/auth", "POST", {"accessToken": token}).get("token")
del token
if not isinstance(jwt, str) or not jwt:
    raise SystemExit("HAPI не выдал токен сессии.")

def projection(settings):
    try:
        defaults = settings["peerSpawnDefaults"]
        models = defaults["models"]
        if not isinstance(models, dict):
            raise ValueError()
        return {
            "agent": defaults["agent"],
            "permissionMode": defaults["permissionMode"],
            "codexModelOverride": bool(models.get("codex")),
            "sessionSummaryContract": settings["sessionSummaryContract"],
            "sessionSummaryInChat": settings["sessionSummaryInChat"],
            "translateInputByDefault": settings["translateInputByDefault"],
        }
    except (TypeError, KeyError, ValueError):
        raise SystemExit("Неожиданная схема hub-settings; изменения не продолжаем.") from None

expected = {
    "agent": "codex",
    "permissionMode": "autoReview",
    "codexModelOverride": False,
    "sessionSummaryContract": True,
    "sessionSummaryInChat": False,
    "translateInputByDefault": False,
}
current = projection(request("/api/hub-settings"))
if sys.argv[1] == "--apply":
    # The API merges per-agent model overrides. Empty codex clears only that override.
    if any(current[k] != expected[k] for k in ("agent", "permissionMode", "codexModelOverride")):
        request("/api/hub-settings", "PUT", {
            "peerSpawnDefaults": {"agent": "codex", "permissionMode": "autoReview", "models": {"codex": ""}}
        })
    # HAPI allows at most one display/behavior flag per request.
    for field in ("sessionSummaryContract", "sessionSummaryInChat", "translateInputByDefault"):
        if current[field] != expected[field]:
            request("/api/hub-settings", "PUT", {field: expected[field]})
actual = projection(request("/api/hub-settings"))
# Print only known settings, never raw API responses or credentials.
for field in expected:
    print(f"{field}: {'OK' if actual[field] == expected[field] else 'DIFF'}")
if actual != expected:
    raise SystemExit("Настройки отличаются от профиля Business Studio.")
print("HAPI defaults: OK")
PY
