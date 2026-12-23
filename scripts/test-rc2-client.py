"""Test the macOS launcher's actual reconnect loop using fake ssh and a PTY.
No network, keys, or credentials. Ubuntu CI exercises Bash, not macOS itself."""
import errno
import os
import pathlib
import pty
import select
import tempfile
import time

base = pathlib.Path(__file__).resolve().parents[1]
launcher = base / "install-macos.sh"

def scenario(codes, expected, require_report=False, remembered=False, expected_urls=None, domain=False, change=False):
    with tempfile.TemporaryDirectory(prefix="studio-client-") as folder:
        root = pathlib.Path(folder)
        home = root / "home"
        keys = home / ".ssh"
        keys.mkdir(parents=True)
        key = keys / "business-studio-203.0.113.10-ed25519"
        key.write_text("synthetic private file")
        pathlib.Path(str(key) + ".pub").write_text("ssh-ed25519 AAAA synthetic\n")
        if remembered:
            (home / "business-studio-server.txt").write_text("203.0.113.10\n")
        opened = root / "opened"
        bindir = root / "bin"
        bindir.mkdir()
        state = root / "calls"
        state.write_text("0")
        ssh = bindir / "ssh"
        ssh.write_text(
            '#!/bin/bash\n'
            'if [[ "$*" == *"PreferredAuthentications=none"* ]]; then exit 255; fi\n'
            'if [[ "$*" == *"id -u | grep"* ]]; then exit 0; fi\n'
            'if [[ "$*" == *"--address-info"* ]]; then echo "$MOCK_ADDRESS"; exit 0; fi\n'
            'if [[ "$*" == *"--install-report"* ]]; then echo "stage=runtime"; echo "last_error_step=runtime-apply"; echo "last_error_reason=github_cli_version_unavailable"; echo "last_error_reason=UNEXPECTED_SYNTHETIC_SECRET"; echo "last_error_step=UNEXPECTED_SYNTHETIC_SECRET"; echo "UNEXPECTED_SYNTHETIC_SECRET"; exit 0; fi\n'
            '[[ "$*" == *"StrictHostKeyChecking=yes"* ]] || exit 99\n'
            'n=$(cat "$MOCK_STATE"); n=$((n+1)); echo "$n" > "$MOCK_STATE"\n'
            'IFS=, read -ra codes <<< "$MOCK_CODES"\n'
            'exit "${codes[n-1]:-99}"\n'
        )
        for name in ("sleep", "nc", "ssh-keygen"):
            path = bindir / name
            path.write_text("#!/bin/sh\nexit 0\n")
            path.chmod(0o755)
        ssh.chmod(0o755)
        resolver = bindir / "dig"
        resolver.write_text("#!/bin/sh\necho 203.0.113.10\n")
        resolver.chmod(0o755)
        opener = bindir / "open"
        opener.write_text('#!/bin/sh\nprintf "%s\\n" "$1" >> "$MOCK_OPENED"\n')
        opener.chmod(0o755)
        pid, fd = pty.fork()
        if pid == 0:
            os.environ.update(HOME=str(home), PATH=f"{bindir}:{os.environ['PATH']}",
                              MOCK_STATE=str(state), MOCK_CODES=",".join(map(str, codes)),
                              MOCK_OPENED=str(opened), MOCK_ADDRESS="studio.example.org" if domain else "203.0.113.10", TERM="xterm")
            os.execvp("bash", ["bash", str(launcher)] + (["--change-address"] if change else []))
        os.write(fd, b"\n1\n" if remembered else (b"studio.example.org\n1\n" if domain else b"203.0.113.10\n1\n"))
        output = b""
        deadline = time.monotonic() + 15
        status = None
        try:
            while time.monotonic() < deadline:
                if select.select([fd], [], [], 0.1)[0]:
                    try: output += os.read(fd, 65536)
                    except OSError as e:
                        if e.errno != errno.EIO: raise
                done, result = os.waitpid(pid, os.WNOHANG)
                if done:
                    status = os.waitstatus_to_exitcode(result)
                    break
            assert status == expected, (status, output.decode(errors="replace"))
            assert int(state.read_text()) == len(codes), output.decode(errors="replace")
            assert (home / "business-studio-server.txt").read_text().strip() == "203.0.113.10"
            if expected_urls is not None:
                assert opened.read_text().splitlines() == expected_urls
            if require_report:
                assert opened.read_text().splitlines() == [str(home / "business-studio-diagnostic.txt")]
            if require_report:
                report = (home / "business-studio-diagnostic.txt").read_text()
                assert "client_exit=255" in report and "stage=runtime" in report and "last_error_step=runtime-apply" in report and "last_error_reason=github_cli_version_unavailable" in report
                assert "UNEXPECTED_SYNTHETIC_SECRET" not in report
            else:
                assert not (home / "business-studio-diagnostic.txt").exists()
        finally:
            os.close(fd)
            if status is None:
                try: os.kill(pid, 9)
                except ProcessLookupError: pass
                os.waitpid(pid, 0)

scenario([255, 255, 0], 0, remembered=True, expected_urls=["https://203.0.113.10"])
scenario([79, 80, 0], 0, expected_urls=[
    "https://auth.openai.com/codex/device",
    "https://github.com/settings/personal-access-tokens/new?name=Business%20Studio&expires_in=none&contents=write&repository_creation=write",
    "https://203.0.113.10",
])
scenario([0], 0, domain=True, expected_urls=["https://studio.example.org"])
scenario([0], 0, domain=True, remembered=True, change=True, expected_urls=["https://studio.example.org"])
scenario([79, 79], 1, expected_urls=["https://auth.openai.com/codex/device"])
scenario([75, 0], 0)
scenario([76, 0], 0)
scenario([78, 0], 0)
scenario([77], 0)
scenario([255, 255, 255, 255], 1, True)
print("PASS launcher bounded reconnect, security handoff, detach, saved IP, browser allowlist and safe diagnostics")
