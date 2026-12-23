"""Exercise the actual developer-side Git identity program using real Git
and synthetic account metadata. No network, root, or real account.
"""
import os
import pathlib
import subprocess
import tempfile

base = pathlib.Path(__file__).resolve().parents[1]
source = (base / 'scripts/git-identity.sh').read_text()
inner = source.split("/bin/bash --noprofile --norc -c '\n", 1)[1].rsplit("\n'\n", 1)[0]
subprocess.run(['bash', '-n', '-c', inner], check=True)
id_address = '12345+fixture-owner@users.noreply.github.com'
legacy_address = 'fixture-owner@users.noreply.github.com'
meta_modern = '12345\tfixture-owner\t2020-01-01T00:00:00Z'
meta_legacy = '12345\tfixture-owner\t2016-01-01T00:00:00Z'


def scenario(name, *, metadata='', data='', managed=True, expect=None,
             manual=True, error=False, existing=None, invalid=False):
    with tempfile.TemporaryDirectory(prefix='studio-identity-ui-') as tmp:
        root = pathlib.Path(tmp)
        home = root / 'home'
        home.mkdir()
        gh = root / 'studio-gh'
        gh.write_text('''#!/bin/bash
set -eu
[[ "$*" == "api --hostname github.com user --jq [.id,.login,.created_at] | @tsv" ]]
[[ -n $MOCK_META ]] || exit 1
printf '%s\\n' "$MOCK_META"
''')
        gh.chmod(0o700)
        env = {'PATH': os.environ['PATH'], 'HOME': str(home), 'LANG': 'C.UTF-8',
               'GIT_CONFIG_NOSYSTEM': '1', 'BUSINESS_STUDIO_MANAGED': str(int(managed)),
               'MOCK_META': metadata}
        if existing:
            for key, value in zip(('user.name', 'user.email'), existing):
                subprocess.run(['git', 'config', '--global', key, value], env=env,
                               cwd=root, check=True)
        script = inner.replace('/usr/local/bin/studio-gh', str(gh))
        result = subprocess.run(['bash', '-c', script], env=env, cwd=root,
                                input=data, text=True, capture_output=True, timeout=4)
        out = result.stdout + result.stderr
        assert result.returncode == int(error), (name, result.returncode, out)
        assert ('https://github.com/settings/emails' in out) == manual, (name, out)
        if manual:
            for required in ['Keep my email addresses private', '@users.noreply.github.com',
                             'Ваш специальный адрес GitHub', 'личную почту']:
                assert required in out, (name, out)
        if invalid:
            assert 'Проверьте и попробуйте ещё раз' in out, (name, out)
        if expect or existing:
            expected = expect or existing
            for key, value in zip(('user.name', 'user.email'), expected):
                actual = subprocess.check_output(['git', 'config', '--global', '--get', key],
                                                 env=env, cwd=root, text=True).strip()
                assert actual == value, (name, key, actual)
        else:
            assert not (home / '.gitconfig').exists(), (name, 'partial identity written')
        if managed and not manual:
            # Auto-onboarding and existing identity do not print the email.
            assert '@users.noreply.github.com' not in out, (name, out)
    print('PASS', name)


scenario('new account: automatic identity without prompts', metadata=meta_modern,
         expect=('fixture-owner', id_address), manual=False)
scenario('legacy account: copy ID-based address', metadata=meta_legacy,
         data=id_address + '\n', expect=('fixture-owner', id_address))
scenario('legacy account: copy original-format address', metadata=meta_legacy,
         data=legacy_address + '\n', expect=('fixture-owner', legacy_address))
scenario('wrong email then retry without aborting', metadata=meta_legacy,
         data='person@example.invalid\n' + legacy_address + '\n',
         expect=('fixture-owner', legacy_address), invalid=True)
scenario('wrong email then cancel: no partial config', metadata=meta_legacy,
         data='person@example.invalid\n0\n', error=True, invalid=True)
scenario('metadata unavailable: default author name and manual email',
         data='\n' + id_address + '\n', expect=('Business Studio', id_address))
scenario('manual installation: name and email', managed=False,
         data='Fixture Studio\n' + legacy_address + '\n',
         expect=('Fixture Studio', legacy_address))
scenario('cancel manual step: no config', managed=False, data='\n0\n', error=True)
scenario('existing identity unchanged', metadata=meta_modern,
         existing=('Existing Fixture', legacy_address), manual=False)
