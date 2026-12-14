"""Initialize private Hub settings once. Never print the access token."""
import json
import os
import secrets
import sys
import tempfile
from pathlib import Path

os.umask(0o077)
path = Path.home() / ".hapi/settings.json"
path.parent.mkdir(exist_ok=True, mode=0o700)
url = "https://" + sys.argv[1]
settings = dict(publicUrl=url, corsOrigins=[url], listenHost="127.0.0.1",
                listenPort=3006, androidPushMode="off", iosPushMode="off")
if not path.exists():
    with tempfile.NamedTemporaryFile(dir=path.parent, mode="w", delete=False) as f:
        json.dump(dict(settings, cliApiToken=secrets.token_urlsafe(32)), f)
    os.link(f.name, path)
    os.unlink(f.name)
actual = json.loads(path.read_text())
if (path.is_symlink() or path.stat().st_mode & 0o077 or not actual.get("cliApiToken")
        or any(actual.get(k) != v for k, v in settings.items())):
    sys.exit("Проверьте права и настройки HAPI. Перезапись отменена.")
