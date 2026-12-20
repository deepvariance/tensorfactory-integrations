"""Exercise the selected PowerShell and packed launchers against loopback and disposable profiles."""

import faulthandler
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from windows_configs import FIXTURES, KEY, MODEL, TARGETS, check_configs, seed_configs

ROOT = Path(__file__).resolve().parents[2]
SHELL = [sys.argv[1], '-NoLogo', '-NoProfile', '-NonInteractive', '-File']
SOURCE = [*SHELL, ROOT / 'install.ps1']
START = time.monotonic()


def progress(message):
    print(f'[{time.monotonic() - START:6.1f}s] {message}', flush=True)
    # Reveal the driver stack if process creation or teardown stalls outside the command deadline.
    faulthandler.dump_traceback_later(45)


def stop_command(process):
    # Keep the Popen handle open. Target only this live launcher and its descendants, never an image name.
    if os.name == 'nt' and process.poll() is None:
        taskkill = Path(os.environ['SystemRoot']) / 'System32/taskkill.exe'
        try:
            subprocess.run([taskkill, '/PID', str(process.pid), '/T', '/F'], timeout=5,
                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        finally:
            if process.poll() is None:
                process.kill()
    elif os.name != 'nt':
        process.kill()
    process.wait(timeout=5)


class FixtureApi(BaseHTTPRequestHandler):
    calls = []

    def log_message(self, *args):
        pass  # The test never logs request headers or bodies.

    def reply(self, status, content):
        self.calls.append((self.path, status))
        route = self.path if self.path in ('/v1/models', '/v1/chat/completions', '/v1/cli/login',
                                           '/v1/cli/token', '/v1/keys/self') else 'unknown'
        print(f'  fixture {self.command} {route}: {status}', flush=True)
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def do_GET(self):
        if self.path != '/v1/models':
            return self.reply(404, b'{}')
        if self.headers.get('Authorization') not in (None, 'Bearer ' + KEY):
            return self.reply(401, b'{"error":{"message":"Invalid key"}}')
        data = json.loads((FIXTURES / 'api/models-final.json').read_bytes())
        data['items'][1]['context_length'] = 131072
        self.reply(200, json.dumps(data).encode())

    def do_DELETE(self):
        if self.path == '/v1/keys/self' and self.headers.get('Authorization') == 'Bearer ' + KEY:
            return self.reply(204, b'')
        self.reply(403, b'{}')

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        if self.path == '/v1/cli/login':
            link = f'http://127.0.0.1:{self.server.server_port}/approve'
            return self.reply(200, json.dumps(dict(device_code='test-device', user_code='TEST-1',
                                                    verification_uri=link, interval=0)).encode())
        if self.path == '/v1/cli/token' and body.get('device_code') == 'test-device':
            return self.reply(200, json.dumps({'api_key': KEY}).encode())
        if self.path != '/v1/chat/completions' or self.headers.get('Authorization') != 'Bearer ' + KEY:
            return self.reply(403, b'{}')
        if body.get('stream') and body.get('model') == MODEL:
            reply = (b'data: {"choices":[{"delta":{"content":"OK"}}]}\n\n'
                     b'data: {"usage":{"prompt_tokens":9,"completion_tokens":1}}\n\n')
            # The first stream includes usage but ends early. It must not count.
            if self.server.complete:
                reply += b'data: [DONE]\n\n'
            self.server.complete = True
            return self.reply(200, reply)
        if body.get('model') != MODEL or body.get('max_tokens') != 1:
            return self.reply(400, b'{}')
        self.reply(200, (FIXTURES / 'api/chat-ok.json').read_bytes())


def snapshot(home):
    return {file.relative_to(home): file.read_bytes() for file in home.rglob('*') if file.is_file()}


def windows_environment():
    # Machine settings only: no user environment, credentials, profile paths or third-party module search paths.
    names = ('SystemRoot', 'SystemDrive', 'WINDIR', 'ComSpec', 'PATHEXT', 'COMPUTERNAME',
             'ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432', 'ProgramData', 'ALLUSERSPROFILE',
             'CommonProgramFiles', 'CommonProgramFiles(x86)', 'CommonProgramW6432',
             'PROCESSOR_ARCHITECTURE', 'PROCESSOR_ARCHITEW6432', 'PROCESSOR_IDENTIFIER', 'PROCESSOR_LEVEL',
             'PROCESSOR_REVISION', 'NUMBER_OF_PROCESSORS', 'OS')
    env = {name: os.environ[name] for name in names if name in os.environ}
    system = Path(env['SystemRoot'])
    native = system / 'System32/WindowsPowerShell/v1.0'
    paths = (Path(shutil.which('node')).parent, system / 'System32', system, system / 'System32/Wbem', native)
    env['PATH'] = os.pathsep.join(map(str, paths))
    env['PSModulePath'] = os.pathsep.join(dict.fromkeys(str(path / 'Modules') for path in (Path(SHELL[0]).parent, native)))
    return env


class Profile:
    def __init__(self, root, base):
        self.home = root / 'user home é 雪'
        self.xdg = self.home / 'custom config'
        self.state = self.xdg / 'tensorfactory'
        self.base = base
        for directory in (self.xdg, self.home / 'Roaming', self.home / 'Local', root / 'tmp'):
            directory.mkdir(parents=True)
        self.env = windows_environment() if os.name == 'nt' else dict(
            PATH=os.defpath, LANG='en_US.UTF-8', XDG_CACHE_HOME=str(root / 'cache'),
            XDG_DATA_HOME=str(root / 'data'), XDG_STATE_HOME=str(root / 'state'))
        self.env.update(HOME=str(self.home), USERPROFILE=str(self.home), XDG_CONFIG_HOME=str(self.xdg),
                        APPDATA=str(self.home / 'Roaming'), LOCALAPPDATA=str(self.home / 'Local'),
                        TEMP=str(root / 'tmp'), TMP=str(root / 'tmp'), TMPDIR=str(root / 'tmp'), NO_PROXY='127.0.0.1',
                        TENSORFACTORY_BASE_URL=base, NO_COLOR='1', TF_BROWSER='none', TF_LOGIN_INTERVAL='0',
                        POWERSHELL_TELEMETRY_OPTOUT='1', POWERSHELL_UPDATECHECK='Off',
                        PSModuleAnalysisCachePath=str(root / 'tmp/modules'), npm_config_cache=str(root / 'npm-cache'))
        self.host_cache = None
        if os.name == 'nt' and Path(SHELL[0]).name.lower() == 'pwsh.exe':
            # PowerShell 7 ConsoleHost.cs:313 profiles noninteractive startup under Platform.CacheDirectory.
            # Only classify this exact file as host activity if the empty host actually created it here.
            blank = root / 'empty.ps1'
            blank.write_bytes(b'')
            cache = Path('AppData/Local/Microsoft/PowerShell/StartupProfileData-NonInteractive')
            self.run('-File', blank, command=SHELL[:-1], key='')
            if (self.home / cache).is_file():
                self.host_cache = cache
                progress(f'Empty host wrote {cache.as_posix()}')

    def assert_unchanged(self, before, reason):
        after = snapshot(self.home)
        changed = {p for p in before.keys() | after.keys() if before.get(p) != after.get(p)}
        if self.host_cache in changed:
            progress(f'Host cache changed: {self.host_cache.as_posix()}')
            changed.remove(self.host_cache)
        if changed:
            paths = ', '.join(ascii(p.as_posix()) for p in sorted(changed))
            raise AssertionError(f'{reason}: {paths}')

    def run(self, *args, command=SOURCE, expected=0, key=KEY, cwd=None):
        # Only command names and fixed test verbs reach the log, never the environment or argument list.
        verb = args[0] if args else 'menu'
        label = f'{Path(command[0]).name} {verb}'
        progress(f'start {label}')
        started = time.monotonic()
        # Descendants of a Windows launcher can keep inherited pipes open past the timeout.
        with tempfile.TemporaryFile() as capture:
            process = subprocess.Popen([*command, *args], env={**self.env, 'TENSORFACTORY_API_KEY': key},
                                       cwd=cwd or self.home, stdin=subprocess.DEVNULL, stdout=capture, stderr=subprocess.STDOUT)
            try:
                process.wait(timeout=35)
            except subprocess.TimeoutExpired:
                progress(f'timeout {label} after 35s')
                stop_command(process)
                raise AssertionError(f'{label} exceeded 35s') from None
            capture.seek(0)
            output = capture.read().decode('utf-8', errors='replace')
        progress(f'end {label}: exit {process.returncode} in {time.monotonic() - started:.1f}s')
        if KEY in output or (key and key in output):
            raise AssertionError('A command printed the dummy key')
        if process.returncode != expected:
            raise AssertionError(f'{label}: expected {expected}, got {process.returncode}: {ascii(output)}')
        return output

    def expect_refusal(self, *args, expected=1, key=KEY, command=SOURCE):
        before = snapshot(self.home)
        self.run(*args, expected=expected, key=key, command=command)
        self.assert_unchanged(before, 'Changed files on refusal')

    def terminal(self, answers, *args):
        tty = self.home.parent / 'terminal input'
        tty.write_text(answers, encoding='utf-8')
        self.env['TF_TTY_IN'] = str(tty)
        try:
            return self.run(*args, key='')
        finally:
            del self.env['TF_TTY_IN']

    def check_privacy(self):
        if os.name == 'nt':
            self.run('-CheckPrivacy', command=[*SHELL, ROOT / 'test/install/windows.ps1'])
            return
        private = [self.state / 'api_key', self.state / 'aider.env', self.home / 'Local/hermes/.env',
                   self.home / '.cline/data/settings/providers.json', self.home / '.cline/data/secrets.json']
        private.extend(file for file in (self.state / 'installs').rglob('*') if file.is_file())
        for file in private:
            stat = file.stat()
            assert stat.st_uid == os.getuid() and stat.st_mode & 0o777 == 0o600, f'Expected owner-only mode: {file}'


def check_setup(profile):
    assert 'status' in profile.run('--help')
    profile.expect_refusal('bad tool', expected=2)
    profile.expect_refusal('opencode', '--model', expected=2)
    profile.expect_refusal('opencode', '--yes', key='')
    profile.expect_refusal('opencode', '--yes', key='tf_invalid_test_key')
    profile.expect_refusal('opencode', '--model', MODEL, '--yes', key='tf_invalid_test_key')
    assert ('/v1/models', 401) in FixtureApi.calls
    assert MODEL in profile.run('models', key='')
    menu = profile.terminal('2\nqwen\n')
    assert 'Set up TensorFactory' in menu and MODEL in menu
    seed_configs(profile)
    # A bad second tool must not leave behind the first tool's settings or a new key.
    qwen = profile.home / TARGETS['qwen']
    original_qwen = qwen.read_bytes()
    qwen.write_bytes(b'{"modelProviders":')
    profile.expect_refusal('opencode', 'qwen', '--yes')
    qwen.write_bytes(original_qwen)
    original = snapshot(profile.home)
    args = (*TARGETS, '--yes', '--model', MODEL)
    profile.run(*args)
    check_configs(profile)
    profile.check_privacy()
    installed = snapshot(profile.home)
    profile.run(*args)
    profile.assert_unchanged(installed, 'Repeated setup changed existing files')
    check_configs(profile)
    previous = len(FixtureApi.calls)
    status = profile.run('status', key='')
    assert status.count(MODEL) == len(TARGETS), status
    assert len(FixtureApi.calls) == previous, 'status must be offline'
    profile.expect_refusal('remove')
    profile.expect_refusal('opencode', '--uninstall')
    check_recovery(profile)
    profile.run('remove', '--yes', key='')
    assert not profile.state.exists(), 'Saved credentials or state survived remove'
    profile.assert_unchanged(original, 'Original files were not restored byte-for-byte')
    assert not any(path.endswith('keys/self') for path, _ in FixtureApi.calls), 'Revoked a user-provided key'
    permissions = 'Windows ACLs' if os.name == 'nt' else 'POSIX modes'
    print(f'All 15 tools: config, {permissions}, repeat setup, offline status, recovery and byte-exact undo passed')


def check_recovery(profile):
    for relative in ('opencode/manifest.json', 'opencode/backup/1'):
        file = profile.state / 'installs' / relative
        original = file.read_bytes()
        file.write_bytes(original[:-1])
        profile.expect_refusal('remove', '--yes')
        profile.expect_refusal('opencode', '--yes')
        file.write_bytes(original)
    config = profile.home / '.codex/config.toml'
    original = config.read_bytes()
    config.write_bytes(original.replace(b'responses', b'changed'))
    profile.expect_refusal('remove', '--yes')
    config.write_bytes(original)
    (profile.xdg / 'opencode/opencode.json').unlink()
    profile.run('doctor', '--yes', key='')
    assert ('/v1/chat/completions', 200) in FixtureApi.calls
    check_configs(profile)


def check_later_edits(profile):
    config = profile.xdg / 'opencode/opencode.json'
    original = config.read_bytes()
    config.write_bytes(b'{"model":"one","model":"two"}')
    profile.expect_refusal('opencode', '--yes')
    config.write_bytes(original)
    profile.run('opencode', '--yes')
    current = json.loads(config.read_bytes())
    current.update(theme='nord', model='ollama/local')
    config.write_text(json.dumps(current), encoding='utf-8')
    profile.run('opencode', '--uninstall', '--yes')
    edited = json.loads(config.read_bytes())
    assert edited['theme'] == 'nord' and edited['model'] == 'ollama/local'
    assert edited['provider'] == json.loads(original)['provider']


def check_login(profile):
    assert 'TEST-1' in profile.terminal('\n', 'login')
    assert (profile.state / 'api_key').read_text() == KEY
    speed = profile.run('speedtest', '--model', MODEL, key='')
    assert '2 completed runs' in speed, 'Interrupted stream affected the speed test'
    profile.run('remove', '--yes', key='')
    assert FixtureApi.calls.count(('/v1/keys/self', 204)) == 1
    assert not profile.state.exists()


def check_artifacts(tarball, wheel):
    with tarfile.open(tarball) as npm, zipfile.ZipFile(wheel) as pypi:
        for source in [ROOT / 'install.ps1', ROOT / 'install.sh', *(ROOT / 'windows').glob('*.ps1')]:
            name = source.relative_to(ROOT).as_posix()
            expected = source.read_bytes()
            assert npm.extractfile('package/' + name).read() == expected, f'npm: {name}'
            assert pypi.read('tensorfactory/' + name) == expected, f'wheel: {name}'


def check_packed(profile, root):
    tarball, = (ROOT / 'packages/npm/dist').glob('*.tgz')
    wheel, = (ROOT / 'packages/python/dist').glob('*.whl')
    check_artifacts(tarball, wheel)
    prefix, venv = root / 'npm package', root / 'python package'
    prefix.mkdir()
    profile.run('install', '--prefix', prefix, '--offline', '--no-audit', '--no-fund', '--ignore-scripts',
                tarball, command=[shutil.which('npm.cmd')], key='')
    uv = [shutil.which('uv')]
    profile.run('venv', '--offline', '--python', sys.executable, venv, command=uv, key='')
    profile.run('pip', 'install', '--offline', '--no-index', '--no-deps', '--python', venv / 'Scripts/python.exe',
                wheel, command=uv, key='')
    npm_version = json.loads((ROOT / 'packages/npm/package.json').read_bytes())['version']
    for folder, suffix, version in ((prefix / 'node_modules/.bin', '.cmd', npm_version),
                                    (venv / 'Scripts', '.exe', wheel.name.split('-')[1])):
        short, long = [folder / ('tf' + suffix)], [folder / ('tensorfactory' + suffix)]
        for name, command in (('tf', short), ('tensorfactory', long)):
            assert profile.run('--version', command=command).strip() == 'tensorfactory ' + version
            help_text = profile.run('--help', command=command)
            assert 'status' in help_text and f'{name} sandbox --help' in help_text
            assert f'{name} login' in profile.run('sandbox', '--help', command=command)
        original = snapshot(profile.home)
        profile.run('opencode', '--model', MODEL, '--yes', command=long)
        assert MODEL in profile.run('status', command=short, key='')
        profile.expect_refusal('remove', key='', command=short)
        result = profile.run('remove', '--yes', command=short, key='')
        assert ('npm uninstall -g tensorfactory' if suffix == '.cmd' else 'pip uninstall tensorfactory') in result
        profile.assert_unchanged(original, f'Packed {suffix} did not restore original files')
        print(f'Packed {suffix} aliases: version, help, sandbox, setup, status and remove passed')

    # npx checks local commands first. Run the installed shim by name, not the .tgz as a command.
    npx = [shutil.which('npx.cmd')]
    assert (prefix / 'node_modules/.bin/tensorfactory.cmd').is_file(), 'Missing local npx command'
    status = profile.run('--offline', '--yes', 'tensorfactory', 'status', command=npx, key='', cwd=prefix)
    assert 'Set it up with: npx tensorfactory setup' in status, f'Unexpected npx status: {ascii(status[:1500])}'
    # Outside the install prefix, require the explicit packaged command from the isolated npm cache.
    usage = profile.run('--offline', '--yes', f'--package={tarball}', '--', 'tensorfactory', '--help', command=npx, key='')
    assert 'npx tensorfactory sandbox --help' in usage, f'Unexpected npx help: {ascii(usage[-1500:])}'
    print('npx tensorfactory: local status and tarball help passed')


packed = '--packed' in sys.argv
progress(f'Python {sys.version.split()[0]}, {"packed" if packed else "source"} suite: starting loopback')
with tempfile.TemporaryDirectory(prefix='tf windows ') as work, ThreadingHTTPServer(('127.0.0.1', 0), FixtureApi) as server:
    server.complete = False
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        root = Path(work).resolve()
        url = f'http://127.0.0.1:{server.server_port}/v1'
        progress('Loopback ready')
        if packed:
            check_packed(Profile(root / 'packed', url), root)
        else:
            isolated = Profile(root / 'source', url)
            check_setup(isolated)
            check_later_edits(isolated)
            check_login(isolated)
    finally:
        progress('Stopping loopback')
        server.shutdown()
        thread.join()
faulthandler.cancel_dump_traceback_later()
print('Smoke suite complete')
