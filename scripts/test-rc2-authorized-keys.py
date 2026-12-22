"""Execute the remote key-install command from each client on synthetic files.

No root or live server: only the root identity/ownership checks are mocked.
The directory, mode setting, content, and key parsing are real.
"""
import os
import pathlib
import re
import subprocess
import tempfile

BASE = pathlib.Path(__file__).resolve().parents[1]


def public_key(directory, name):
    key = directory / name
    subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '',
                    '-C', name, '-f', str(key)], check=True)
    return pathlib.Path(str(key) + '.pub').read_text().strip()


def fingerprints(path):
    info = subprocess.check_output(['ssh-keygen', '-E', 'sha256', '-lf', str(path)], text=True)
    return [line.split()[1] for line in info.splitlines()]


with tempfile.TemporaryDirectory(prefix='studio-authorized-keys-') as folder:
    root = pathlib.Path(folder)
    old = public_key(root, 'existing')
    new = public_key(root, 'business-studio')
    old_fp = fingerprints(root / 'existing.pub')[0]
    new_fp = fingerprints(root / 'business-studio.pub')[0]
    bindir = root / 'bin'
    bindir.mkdir()
    for name, body in [('id', 'printf "0\\n"'), ('chown', 'exit 0')]:
        stub = bindir / name
        stub.write_text('#!/bin/sh\n' + body + '\n')
        stub.chmod(0o755)
    env = dict(os.environ, PATH=str(bindir) + os.pathsep + os.environ['PATH'])
    for launcher in ('install-windows.ps1', 'install-macos.sh'):
        lines = (BASE / launcher).read_text(encoding='utf-8-sig').splitlines()
        assignments = [line.strip() for line in lines
                       if 'remote' in line and 'set -eu; umask 077;' in line
                       and 'authorized_keys' in line]
        assert len(assignments) == 1, launcher
        match = re.fullmatch(r'(?:\$remote\s*=\s*|remote=)"(.*)"', assignments[0])
        assert match, launcher
        for case, initial, expected in (
            ('missing', None, [new_fp]),
            ('empty', '', [new_fp]),
            ('previous-key-no-lf', old, [old_fp, new_fp]),
            ('previous-key-with-lf', old + '\n', [old_fp, new_fp]),
            ('glued-comment', old + new + '\n', [old_fp, new_fp]),
            ('already-present', old + '\n' + new + '\n', [old_fp, new_fp]),
        ):
            directory = root / (launcher + '-' + case)
            directory.mkdir(mode=0o700)
            sshdir = directory / '.ssh'
            authorized = sshdir / 'authorized_keys'
            if initial is not None:
                sshdir.mkdir(mode=0o700)
                authorized.write_text(initial)
            command = match[1].replace('/root/.ssh', str(sshdir)).replace('$pub', new)
            subprocess.run(['bash', '-c', command], env=env, check=True)
            after = authorized.read_bytes()
            if initial is not None:
                assert after.startswith(initial.encode()), (launcher, case)
            assert after.decode().splitlines().count(new) == 1, (launcher, case)
            assert fingerprints(authorized) == expected, (launcher, case)
            assert authorized.stat().st_mode & 0o777 == 0o600, (launcher, case)
            # Repeat without any further edits; the exact key line is idempotent.
            subprocess.run(['bash', '-c', command], env=env, check=True)
            assert authorized.read_bytes() == after, (launcher, case)
        print('PASS', launcher, 'key append: missing, empty, missing LF, glued comment, existing, idempotent')
