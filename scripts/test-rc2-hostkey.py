"""Exercise the actual Bash launcher with synthetic OpenSSH keys and transport.
No connection to a real server, no actual credentials or known_hosts changes.
"""
import errno
import os
import pathlib
import pty
import select
import subprocess
import tempfile
import time

LAUNCHER = pathlib.Path(__file__).resolve().parents[1] / 'install-macos.sh'
IP = '203.0.113.10'


def scenario(probe, answer, success, *, existing_pin=False, password=False,
             bad_scan=False, expected_scan=False):
    with tempfile.TemporaryDirectory(prefix='studio-hostkey-') as folder:
        root = pathlib.Path(folder)
        home = root / 'home'
        sshdir = home / '.ssh'
        sshdir.mkdir(parents=True)
        bindir = root / 'bin'
        bindir.mkdir()
        for name in ('old', 'new'):
            subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(root / name)], check=True)
        old, new = [IP + ' ' + ' '.join((root / (name + '.pub')).read_text().split()[:2]) + '\n'
                    for name in ('old', 'new')]
        new_fingerprint = subprocess.check_output(['ssh-keygen', '-E', 'sha256', '-lf', str(root / 'new.pub')], text=True).split()[1]
        old_fingerprint = subprocess.check_output(['ssh-keygen', '-E', 'sha256', '-lf', str(root / 'old.pub')], text=True).split()[1]
        known = sshdir / 'known_hosts'
        known_original = old + old.replace(IP, 'unrelated.example')
        known.write_text(known_original)
        pin = sshdir / f'business-studio-{IP}-hostkey'
        if existing_pin:
            pin.write_text(old)
        key = sshdir / f'business-studio-{IP}-ed25519'
        key.write_text('fake private file')
        pathlib.Path(str(key) + '.pub').write_text('ssh-ed25519 AAAA synthetic\n')
        scan_file = root / 'scan'
        scan_file.write_text(new + (old if bad_scan else ''))
        log = root / 'log'
        log.touch()
        (bindir / 'ssh-keyscan').write_text('''#!/bin/bash
printf 'scan\\n' >> "$MOCK_LOG"
cat "$SCAN_FILE"
''')
        (bindir / 'ssh').write_text('''#!/bin/bash
if [[ "$*" == *PreferredAuthentications=none* ]]; then
  [[ "$*" == *StrictHostKeyChecking=yes* && "$*" == *PubkeyAuthentication=no* && "$*" == *PasswordAuthentication=no* && "$*" == *KbdInteractiveAuthentication=no* && "$*" == *BatchMode=yes* ]] || exit 99
  if grep -qx probe "$MOCK_LOG"; then echo "Permission denied (publickey,password)." >&2; exit 255; fi
  echo probe >> "$MOCK_LOG"
  printf '%s\\n' "$MOCK_PROBE" >&2
  exit 255
fi
if [[ $REQUIRE_PIN == 1 ]]; then
  [[ "$*" == *StrictHostKeyChecking=yes* && "$*" == *UserKnownHostsFile=~/.ssh/business-studio-203.0.113.10-hostkey* && "$*" == *GlobalKnownHostsFile=none* && "$*" == *HostKeyAlgorithms=ssh-ed25519* ]] || exit 99
  cmp -s "$HOME/.ssh/business-studio-203.0.113.10-hostkey" "$EXPECTED_PIN" || exit 99
fi
if [[ "$*" == *PreferredAuthentications=password,keyboard-interactive* ]]; then
  echo password >> "$MOCK_LOG"
  touch "$PASSWORD_OK"
  exit 0
fi
if [[ "$*" == *"id -u | grep"* ]]; then
  echo key >> "$MOCK_LOG"
  if [[ $EXPECT_PASSWORD == 1 && ! -f $PASSWORD_OK ]]; then exit 255; fi
  exit 0
fi
if [[ "$*" == *--address-info* ]]; then echo 203.0.113.10; exit 0; fi
[[ "$*" == *StrictHostKeyChecking=yes* ]] || exit 99
echo install >> "$MOCK_LOG"
exit 0
''')
        (bindir / 'open').write_text('#!/bin/sh\nexit 0\n')
        (bindir / 'nc').write_text('#!/bin/sh\nexit 0\n')
        expected_pin = root / 'expected-pin'
        expected_pin.write_text(new if expected_scan else old)
        for exe in bindir.iterdir():
            exe.chmod(0o755)
        pid, fd = pty.fork()
        if pid == 0:
            os.environ.update(HOME=str(home), PATH=f'{bindir}:{os.environ["PATH"]}',
                              MOCK_LOG=str(log), MOCK_PROBE=probe, SCAN_FILE=str(scan_file), EXPECTED_PIN=str(expected_pin),
                              REQUIRE_PIN='1' if success and (existing_pin or expected_scan) else '0',
                              EXPECT_PASSWORD='1' if password else '0', PASSWORD_OK=str(root / 'password'), TERM='xterm')
            os.execvp('bash', ['bash', str(LAUNCHER)])
        selection = {'match': new_fingerprint, 'wrong': old_fingerprint, 'cancel': '', 'none': None}[answer]
        inputs = [IP, '1']
        if selection is not None:
            inputs.append(selection)
        os.write(fd, ('\n'.join(inputs) + '\n').encode())
        status = None
        output = b''
        try:
            until = time.monotonic() + 15
            while time.monotonic() < until:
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
            assert status == (0 if success else 1), (status, output.decode(errors='replace'))
            calls = log.read_text().splitlines()
            assert calls[0] == 'probe', calls
            assert ('scan' in calls) == expected_scan, calls
            assert known.read_text() == known_original
            assert not list(sshdir.glob('.studio-hostkey.*'))
            if success:
                assert 'install' in calls
                assert ('password' in calls) == password
                if password:
                    assert 'ssh-ed25519 AAAA business-studio' not in output.decode(errors='replace')
                if expected_scan:
                    assert calls[1] == 'scan' and pin.read_text() == new
                elif existing_pin:
                    assert pin.read_text() == old
                else:
                    assert not pin.exists()
            else:
                assert all(call in ('probe', 'scan') for call in calls), calls
                if existing_pin:
                    assert pin.read_text() == old
                else:
                    assert not pin.exists()
        finally:
            os.close(fd)
            if status is None:
                os.kill(pid, 9)
                os.waitpid(pid, 0)


changed = 'WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!'
scenario('Permission denied (publickey).', 'none', True)
scenario(changed, 'cancel', False)
scenario(changed, 'wrong', False, expected_scan=True)
scenario(changed, 'match', False, bad_scan=True, expected_scan=True)
scenario(changed, 'match', True, password=True, expected_scan=True)
scenario(changed, 'wrong', False, existing_pin=True, expected_scan=True)
scenario(changed, 'match', True, existing_pin=True, expected_scan=True)
scenario('Permission denied (publickey).', 'none', True, existing_pin=True)
scenario('WARNING: REVOKED HOST KEY DETECTED!', 'none', False)
print('PASS host-key recovery: consent, exact fingerprint, no credentials on failure, isolated pin, password path, revoked host')
