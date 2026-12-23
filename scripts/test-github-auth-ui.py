"""Test the actual developer-side GitHub auth program on a synthetic PTY.

Only the gh executable is replaced with a local fixture. No root, live account,
network, real token or credentials are used. Storage and terminal echo are real.
"""
import errno
import os
import pathlib
import pty
import select
import stat
import subprocess
import tempfile
import termios
import time

base = pathlib.Path(__file__).resolve().parents[1]
source = (base / 'scripts/github-auth.sh').read_text()
begin = "/bin/bash --noprofile --norc -c '\n"
end = '\n\' bash "$1" "$browser_attempted"'
inner = source.split(begin, 1)[1].rsplit(end, 1)[0]
assert inner
subprocess.run(['bash', '-n', '-c', inner], check=True)
url = 'https://github.com/settings/personal-access-tokens/new?name=Business%20Studio&expires_in=none&contents=write&repository_creation=write'
for path in ['install-windows.ps1', 'install-macos.sh', 'docs/quick-start.md']:
    assert url in (base / path).read_text(encoding='utf-8-sig'), path
assert url in inner
token = 'github_pat_SYNTHETIC_TEST_ONLY_NOT_A_REAL_CREDENTIAL'
prompt = 'Вставьте ключ GitHub (1 — показать ссылку на форму, 0 — остановить): '
confirmation = 'Это ваш аккаунт? Enter — подтвердить, 0 — отменить: '


def scenario(name, handoff, replies, *, success=False, urls=0, api_status=0,
             confirm=None, invalid=False):
    with tempfile.TemporaryDirectory(prefix='studio-github-ui-') as tmp:
        root = pathlib.Path(tmp)
        home = root / 'home'
        home.mkdir(mode=0o700)
        gh = root / 'gh'
        gh.write_text('''#!/bin/bash
set -eu
[[ "$*" == "api --hostname github.com user --jq .login" ]]
[[ $GH_TOKEN == github_pat_SYNTHETIC_TEST_ONLY_NOT_A_REAL_CREDENTIAL ]]
[[ $GH_PROMPT_DISABLED == 1 ]]
printf '%s\\n' called >> "$MOCK_LOG"
if [[ $MOCK_STATUS == 0 ]]; then printf '%s\\n' synthetic-owner; else exit 1; fi
''')
        gh.chmod(0o700)
        log = root / 'called'
        script = inner.replace('/usr/bin/gh', str(gh))
        env = {**os.environ, 'HOME': str(home), 'LANG': 'C.UTF-8',
               'MOCK_LOG': str(log), 'MOCK_STATUS': str(api_status)}
        master, slave = pty.openpty()
        process = subprocess.Popen(['bash', '--noprofile', '--norc', '-c', script,
                                    'bash', '--login', str(handoff)],
                                   stdin=slave, stdout=slave, stderr=slave, env=env)
        os.close(slave)
        output = bytearray()
        offset = 0

        def drain(timeout=0.05):
            if select.select([master], [], [], timeout)[0]:
                try:
                    output.extend(os.read(master, 65536))
                except OSError as exc:
                    if exc.errno != errno.EIO:
                        raise

        def wait_prompt(text, *, hidden):
            nonlocal offset
            needle = text.encode()
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                drain()
                index = output.find(needle, offset)
                if index != -1:
                    echo = bool(termios.tcgetattr(master)[3] & termios.ECHO)
                    if echo != hidden:
                        offset = index + len(needle)
                        return
                if process.poll() is not None:
                    break
            raise AssertionError((name, 'missing prompt or echo policy', text,
                                  bytes(output).decode(errors='replace')))

        try:
            for reply in replies:
                wait_prompt(prompt, hidden=True)
                os.write(master, (reply + '\n').encode())
            if confirm is not None:
                wait_prompt(confirmation, hidden=False)
                os.write(master, (confirm + '\n').encode())
            assert process.wait(timeout=5) == (0 if success else 1), name
            for _ in range(4):
                drain()
            transcript = bytes(output).decode(errors='replace')
            assert token not in transcript, (name, 'secret was echoed')
            assert transcript.count(url) == urls, (name, 'URL visibility', transcript)
            assert 'GitHub — облачное хранилище' in transcript and 'Generate token' in transcript
            assert 'Repository creation — Read and write' in transcript and 'All repositories' in transcript
            assert 'Add permissions' in transcript
            assert 'существующим и будущим' in transcript
            path = home / '.config/business-studio/github-token'
            assert path.exists() == success, (name, 'unexpected storage')
            should_call = token in replies
            assert log.exists() == should_call, (name, 'unexpected API call')
            if should_call:
                assert log.read_text().splitlines() == ['called']
            if invalid:
                assert 'начинающийся с github_pat_' in transcript
            if success:
                assert path.read_text() == token + '\n'
                assert stat.S_IMODE(path.stat().st_mode) == 0o600
                assert stat.S_IMODE(path.parent.stat().st_mode) == 0o700
                # Existing status path still checks identity with no secret output.
                result = subprocess.run(['bash', '-c', script, 'bash', '--status', '0'],
                                        env=env, text=True, capture_output=True, check=True)
                assert 'GitHub account: synthetic-owner' in result.stdout
                assert token not in result.stdout + result.stderr
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            os.close(master)
    print('PASS', name)


scenario('managed: no long URL; hidden token; confirmed account', 1, [token],
         success=True, confirm='')
scenario('managed: show link on request; blank input; then token', 1, ['1', '', token],
         success=True, urls=1, confirm='')
scenario('manual: URL shown immediately', 0, [token], success=True, urls=1, confirm='')
scenario('managed: repeat link then cancellation before auth', 1, ['1', '1', '0'], urls=2)
scenario('wrong token format: no API call or storage', 1, ['not_a_token'], invalid=True)
scenario('GitHub rejects key: no storage', 1, [token], api_status=1)
scenario('owner cancels after identity check: no storage', 1, [token], confirm='0')
