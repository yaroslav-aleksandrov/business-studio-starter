"""Compile literal Python heredocs in installer shell scripts, without executing them."""
from pathlib import Path
import re
for path in [Path("setup.sh"), *Path("scripts").glob("*.sh")]:
    lines = path.read_text().splitlines()
    pos = 0
    while pos < len(lines):
        match = re.search(r"""\bpython3\b.*<<['"]?(PY[A-Z0-9_]*)['"]?\s*$""", lines[pos])
        if match:
            start = pos + 1
            marker = match.group(1)
            pos = start
            while pos < len(lines) and lines[pos] != marker:
                pos += 1
            if pos == len(lines):
                raise SystemExit(f"{path}: unclosed Python heredoc")
            compile("\n".join(lines[start:pos]) + "\n", f"{path}:{start + 1}", "exec")
            print(f"PASS {path}:{start+1}")
        pos += 1
