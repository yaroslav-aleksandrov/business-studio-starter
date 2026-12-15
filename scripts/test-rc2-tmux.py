"""Exercise the actual shared tmux supervisor with synthetic input and lost clients.
No root, systemd, network, real credentials or VPS."""
import os
import pathlib
import pty
import signal
import subprocess
import tempfile
import time

base = pathlib.Path(__file__).resolve().parents[1]
common = base / "scripts/session-common.sh"

def wait(check, msg):
    for _ in range(100):
        if check():
            return
        time.sleep(0.1)
    raise AssertionError(msg)

with tempfile.TemporaryDirectory(prefix="studio-rc2-") as directory:
    run = pathlib.Path(directory)
    sock = run / "tmux.sock"
    worker = run / "worker.sh"
    worker.write_text(
        'set -euo pipefail\nsource "$1"\nrun=$2\n'
        'printf "ready\\n" > "$run/ready"\n'
        'IFS= read -rs answer\n'
        '[[ $answer == synthetic-input ]]\n'
        'write_result 76\n'
    )
    def tmux(*args, check=True):
        return subprocess.run(
            ["tmux", "-S", str(sock), *args],
            text=True, capture_output=True, check=check
        )
    command = f"exec bash {worker} {common} {run}"
    supervisor = subprocess.Popen(
        ["bash", "-c",
         'set -euo pipefail; source "$1"; run=$2; sock="$run/tmux.sock"; supervise_session "$3"',
         "bash", str(common), str(run), command],
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        env={**os.environ, "TERM": "xterm", "TMUX": ""}
    )
    clients = []
    def attach():
        pid, fd = pty.fork()
        if pid == 0:
            os.environ["TERM"] = "xterm"
            os.execvp("tmux", ["tmux", "-S", str(sock), "attach-session", "-d", "-t", "install"])
        clients.append((pid, fd))
        wait(lambda: bool(tmux("list-clients", "-F", "#{client_pid}", check=False).stdout.strip()),
             "client did not attach")
        return pid, fd
    try:
        wait(lambda: (run / "ready").exists(), "worker not ready")
        pane = tmux("display-message", "-p", "-t", "install:0.0", "#{pane_pid}").stdout.strip()
        pid, fd = attach()
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        os.close(fd)
        clients.remove((pid, fd))
        wait(lambda: not tmux("list-clients", "-F", "#{client_pid}", check=False).stdout.strip(),
             "old client not detached")
        assert tmux("has-session", "-t", "install", check=False).returncode == 0
        assert pane == tmux("display-message", "-p", "-t", "install:0.0", "#{pane_pid}").stdout.strip()
        pid, fd = attach()
        assert pane == tmux("display-message", "-p", "-t", "install:0.0", "#{pane_pid}").stdout.strip()
        tmux("send-keys", "-t", "install:0.0", "synthetic-input", "Enter")
        assert supervisor.wait(timeout=15) == 0
        assert (run / "result").read_text().strip() == "76"
        assert not tmux("has-session", "-t", "install", check=False).returncode == 0
        print("PASS same tmux worker survives killed client; reattach, hidden input, exit 76")
    finally:
        tmux("kill-server", check=False)
        for pid, fd in clients:
            try: os.kill(pid, signal.SIGKILL)
            except ProcessLookupError: pass
            try: os.waitpid(pid, 0)
            except ChildProcessError: pass
            os.close(fd)
        if supervisor.poll() is None:
            supervisor.terminate()
            supervisor.wait(timeout=10)

# A successful finish must remain visible until the owner acknowledges it.
with tempfile.TemporaryDirectory(prefix="studio-rc2-final-") as directory:
    run = pathlib.Path(directory)
    sock = run / "tmux.sock"
    worker = run / "worker.sh"
    worker.write_text(
        'set -euo pipefail\nsource "$1"\nrun=$2\n'
        'run_worker bash -c "echo synthetic-final; touch $run/ready"\n'
    )
    command = f"exec bash {worker} {common} {run}"
    supervisor = subprocess.Popen(
        ["bash", "-c",
         'set -euo pipefail; source "$1"; run=$2; sock="$run/tmux.sock"; supervise_session "$3"',
         "bash", str(common), str(run), command],
        stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        env={**os.environ, "TERM": "xterm", "TMUX": ""}
    )
    try:
        wait(lambda: (run / "ready").exists(), "final worker not ready")
        assert not (run / "result").exists()
        assert supervisor.poll() is None
        subprocess.run(["tmux", "-S", str(sock), "send-keys", "-t", "install:0.0", "Enter"], check=True)
        assert supervisor.wait(timeout=15) == 0
        assert (run / "result").read_text().strip() == "0"
        print("PASS final screen remains until explicit acknowledgement")
    finally:
        subprocess.run(["tmux", "-S", str(sock), "kill-server"], capture_output=True)
        if supervisor.poll() is None:
            supervisor.terminate()
            supervisor.wait(timeout=10)
