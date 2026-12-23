"""Exercise new-install password-first and fallback in the actual Bash launcher.
SSH transport and keys are synthetic; no real server or secrets.
"""
import errno
import os
import pathlib
import pty
import select
import tempfile
import time

LAUNCHER = pathlib.Path(__file__).resolve().parents[1] / 'install-macos.sh'
IP = '203.0.113.10'


def scenario(name, *, existing=False, password_codes=(), key_codes=(), inputs=(),
             post_probe='Permission denied (publickey,password).', change=False,
             expected_calls=(), expected_status=0, manual=False):
    with tempfile.TemporaryDirectory(prefix='studio-bootstrap-') as tmp:
        root = pathlib.Path(tmp)
        home, bindir = root / 'home', root / 'bin'
        keys = home / '.ssh'
        keys.mkdir(parents=True)
        bindir.mkdir()
        key = keys / f'business-studio-{IP}-ed25519'
        if existing:
            key.write_text('synthetic private file')
            pathlib.Path(str(key) + '.pub').write_text('ssh-ed25519 AAAA synthetic\n')
        (bindir / 'ssh-keygen').write_text("""#!/bin/bash
while [[ $# -gt 0 ]]; do
  if [[ $1 == -f ]]; then
    printf 'synthetic private file' > "$2"
    printf 'ssh-ed25519 AAAA synthetic\\n' > "$2.pub"
    exit 0
  fi
  shift
done
exit 99
""")
        (bindir / 'ssh').write_text("""#!/bin/bash
set -eu
log="$MOCK_LOG"
next_code() {
  local kind=$1 codes=$2 count
  count=$(grep -c "^$kind$" "$log" || true)
  echo "$kind" >> "$log"
  IFS=, read -ra list <<< "$codes"
  exit "${list[count]:-99}"
}
if [[ "$*" == *PreferredAuthentications=none* ]]; then
  [[ "$*" == *StrictHostKeyChecking=yes* && "$*" == *BatchMode=yes* && "$*" == *PubkeyAuthentication=no* && "$*" == *PasswordAuthentication=no* ]] || exit 99
  if grep -qx probe "$log"; then echo "$POST_PROBE" >&2; else echo 'Permission denied (publickey,password).' >&2; fi
  echo probe >> "$log"
  exit 255
fi
if [[ "$*" == *PreferredAuthentications=password,keyboard-interactive* ]]; then
  [[ "$*" == *PubkeyAuthentication=no* && "$*" == *NumberOfPasswordPrompts=1* && "$*" == *authorized_keys* ]] || exit 99
  if grep -qx password "$log"; then [[ "$*" == *StrictHostKeyChecking=yes* ]] || exit 99; fi
  next_code password "$PASSWORD_CODES"
fi
if [[ "$*" == *'id -u | grep'* ]]; then
  [[ "$*" == *PreferredAuthentications=publickey* && "$*" == *PasswordAuthentication=no* && "$*" == *KbdInteractiveAuthentication=no* ]] || exit 99
  if grep -qx password "$log"; then [[ "$*" == *StrictHostKeyChecking=yes* ]] || exit 99; fi
  next_code key "$KEY_CODES"
fi
if [[ "$*" == *--address-info* ]]; then echo 203.0.113.10; exit 0; fi
[[ "$*" == *StrictHostKeyChecking=yes* ]] || exit 99
echo install >> "$log"
exit 0
""")
        (bindir / 'pbcopy').write_text('#!/bin/sh\ncat > "$MOCK_COPY"\n')
        (bindir / 'open').write_text('#!/bin/sh\nexit 0\n')
        (bindir / 'nc').write_text('#!/bin/sh\nexit 0\n')
        for exe in bindir.iterdir():
            exe.chmod(0o755)
        log, copy = root / 'calls', root / 'copied'
        log.touch()
        pid, fd = pty.fork()
        if pid == 0:
            os.environ.update(HOME=str(home), PATH=f'{bindir}:{os.environ["PATH"]}',
                              MOCK_LOG=str(log), MOCK_COPY=str(copy), POST_PROBE=post_probe,
                              PASSWORD_CODES=','.join(map(str, password_codes)),
                              KEY_CODES=','.join(map(str, key_codes)), TERM='xterm')
            os.execvp('bash', ['bash', str(LAUNCHER)] + (['--change-address'] if change else []))
        answers = [IP, '1'] + ([] if existing else ['']) + list(inputs)
        os.write(fd, ('\n'.join(answers) + '\n').encode())
        status, output = None, b''
        try:
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                if select.select([fd], [], [], 0.1)[0]:
                    try:
                        output += os.read(fd, 65536)
                    except OSError as exc:
                        if exc.errno != errno.EIO:
                            raise
                done, result = os.waitpid(pid, os.WNOHANG)
                if done:
                    status = os.waitstatus_to_exitcode(result)
                    break
            transcript = output.decode(errors='replace')
            assert status == expected_status, (name, status, transcript)
            assert log.read_text().splitlines() == list(expected_calls), (name, log.read_text(), transcript)
            assert copy.exists() == manual, (name, transcript)
            assert ('ssh-ed25519 AAAA business-studio' in transcript) == manual, (name, transcript)
            if manual:
                assert copy.read_text().strip() == 'ssh-ed25519 AAAA business-studio'
            assert 'Ваш вариант:' not in transcript
        finally:
            os.close(fd)
            if status is None:
                os.kill(pid, 9)
                os.waitpid(pid, 0)
    print('PASS', name)


scenario('fresh: default automatic password', password_codes=[0], key_codes=[0],
         expected_calls=['probe', 'password', 'key', 'install'])
scenario('resume: working key, no password', existing=True, key_codes=[0],
         expected_calls=['probe', 'key', 'install'])
scenario('existing local key not accepted, automatic password', existing=True,
         password_codes=[0], key_codes=[255, 0],
         expected_calls=['probe', 'key', 'probe', 'password', 'key', 'install'])
scenario('existing key rejected and host unverified: stop without password', existing=True, key_codes=[255],
         post_probe='Host key verification failed.', expected_calls=['probe', 'key', 'probe'], expected_status=1)
scenario('mistyped password: explicit retry', password_codes=[255, 0], key_codes=[0], inputs=[''],
         expected_calls=['probe', 'password', 'probe', 'password', 'key', 'install'])
scenario('no password: manual fallback', password_codes=[255], key_codes=[0], inputs=['1', ''],
         expected_calls=['probe', 'password', 'probe', 'key', 'install'], manual=True)
scenario('password succeeded but key failed: manual fallback', password_codes=[0], key_codes=[255, 0],
         inputs=['1', ''], expected_calls=['probe', 'password', 'key', 'probe', 'key', 'install'], manual=True)
scenario('manual key still not accepted: stop', password_codes=[255], key_codes=[255], inputs=['1', ''],
         expected_calls=['probe', 'password', 'probe', 'key'], expected_status=1, manual=True)
scenario('cancel after failed password', password_codes=[255], inputs=['0'],
         expected_calls=['probe', 'password', 'probe'], expected_status=1)
for bad in ('Host key verification failed.', 'WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!',
            'WARNING: REVOKED HOST KEY DETECTED!', 'Connection timed out'):
    scenario(f'unsafe/unavailable host: {bad}', password_codes=[255], post_probe=bad,
             expected_calls=['probe', 'password', 'probe'], expected_status=1)
scenario('maintenance: explicit manual choice preserved', inputs=['1', ''], key_codes=[0], change=True,
         expected_calls=['probe', 'key', 'install'], manual=True)
