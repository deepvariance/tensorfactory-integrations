"""Exercise the selected PowerShell and packed launchers against loopback and disposable profiles."""

import contextlib
import ctypes
import faulthandler
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from windows_configs import (FIXTURES, KEY, LONG, MODEL, SECURITY, SMALL, TARGETS, catalog, check_configs, read_json,
                             seed_configs)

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
    extra = []  # models a test adds to the list later
    newest = '0.5.0'  # the version the package registries answer
    registry = ('/npm/tensorfactory/latest', '/pypi/tensorfactory/json', '/registry-down')

    def log_message(self, *args):
        pass  # The test never logs request headers or bodies.

    def reply(self, status, content):
        self.calls.append((self.path, status))
        route = self.path if self.path in ('/v1/models', '/v1/chat/completions', '/v1/cli/login',
                                           '/v1/cli/token', '/v1/keys/self', *self.registry) else 'unknown'
        print(f'  fixture {self.command} {route}: {status}', flush=True)
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def do_GET(self):
        if self.path in self.registry:
            # A package registry never gets the API key.
            if 'Authorization' in self.headers or self.path == '/registry-down':
                return self.reply(400 if 'Authorization' in self.headers else 503, b'{}')
            body = {'version': self.newest} if self.path.startswith('/npm') else {'info': {'version': self.newest}}
            return self.reply(200, json.dumps(body).encode())
        if self.path != '/v1/models':
            return self.reply(404, b'{}')
        if self.headers.get('Authorization') not in (None, 'Bearer ' + KEY):
            return self.reply(401, b'{"error":{"message":"Invalid key"}}')
        data = catalog()
        data['items'] += self.extra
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


def file_security(file):
    """Owner and mode bits on POSIX. On Windows: owner SID, DACL protection and the ACEs in order.

    Only the DACL auto-inherited flag (AI) is ignored: Windows sets it on any rewrite without
    changing who can open the file.
    """
    if os.name != 'nt':
        info = file.stat()
        return info.st_uid, stat.S_IMODE(info.st_mode)
    advapi = ctypes.WinDLL('advapi32', use_last_error=True)
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    out = ctypes.POINTER(ctypes.c_void_p)
    # GetNamedSecurityInfoW(name, type, info, ppsidOwner, ppsidGroup, ppDacl, ppSacl, ppSecurityDescriptor)
    advapi.GetNamedSecurityInfoW.argtypes = [ctypes.c_wchar_p, ctypes.c_int, ctypes.c_uint32, out, out, out, out, out]
    advapi.GetNamedSecurityInfoW.restype = ctypes.c_uint32
    advapi.IsValidSecurityDescriptor.argtypes = [ctypes.c_void_p]
    advapi.ConvertSecurityDescriptorToStringSecurityDescriptorW.argtypes = [
        ctypes.c_void_p, ctypes.c_uint32, ctypes.c_uint32, out, ctypes.c_void_p]
    kernel.LocalFree.argtypes = [ctypes.c_void_p]
    kernel.LocalFree.restype = ctypes.c_void_p
    owner, dacl, descriptor, text = ctypes.c_void_p(), ctypes.c_void_p(), ctypes.c_void_p(), ctypes.c_void_p()
    sections = 0x1 | 0x4  # OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION
    # SE_FILE_OBJECT. Owner and DACL point into the descriptor; only the descriptor is freed.
    error = advapi.GetNamedSecurityInfoW(str(file), 1, sections, ctypes.byref(owner), None,
                                         ctypes.byref(dacl), None, ctypes.byref(descriptor))
    if error:
        raise ctypes.WinError(error)
    try:
        assert descriptor.value and advapi.IsValidSecurityDescriptor(descriptor), f'Invalid security descriptor: {file.name}'
        # A NULL DACL grants everyone full access; never treat it as a comparable ACL.
        assert owner.value and dacl.value, f'Missing owner or NULL DACL: {file.name}'
        if not advapi.ConvertSecurityDescriptorToStringSecurityDescriptorW(descriptor, 1, sections, ctypes.byref(text), None):
            raise ctypes.WinError(ctypes.get_last_error())
        sddl = ctypes.wstring_at(text.value)
    finally:
        if text.value:
            kernel.LocalFree(text)
        kernel.LocalFree(descriptor)
    parsed = re.fullmatch(r'O:(S(?:-\d+)+|[A-Z]{2})D:((?:P|AI|AR|NO_ACCESS_CONTROL)*)((?:\([^()]+\))+)', sddl)
    # Never print the SDDL: it names the account's SID.
    assert parsed, f'Unexpected owner or DACL form (empty or unparsed): {file.name}'
    sid, flags, aces = parsed.groups()
    return sid, 'P' in flags, tuple(re.findall(r'\([^()]+\)', aces))


def assert_security(expected, reason):
    # Names only: the values carry SIDs or modes of the test account.
    changed = sorted(file.name for file, value in expected.items() if file_security(file) != value)
    assert not changed, f'{reason}: {", ".join(changed)}'


@contextlib.contextmanager
def commit_blocked(file):
    """Let the installer read this existing file, but make any write, replace or delete of it fail."""
    if os.name == 'nt':
        kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        kernel.CreateFileW.argtypes = [ctypes.c_wchar_p, ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p,
                                       ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p]
        kernel.CreateFileW.restype = ctypes.c_void_p
        kernel.CloseHandle.argtypes = [ctypes.c_void_p]
        # GENERIC_READ, FILE_SHARE_READ only (no write or delete sharing), OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL
        handle = kernel.CreateFileW(str(file), 0x80000000, 1, None, 3, 0x80, None)
        if handle in (None, ctypes.c_void_p(-1).value):
            raise ctypes.WinError(ctypes.get_last_error())
        try:
            yield
        finally:
            kernel.CloseHandle(handle)
        return
    parent = file.parent
    mode = stat.S_IMODE(parent.stat().st_mode)
    parent.chmod(0o555)
    try:
        assert not os.access(parent, os.W_OK), 'Run the POSIX suite as a regular user: root ignores directory modes'
        yield
    finally:
        parent.chmod(mode)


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

    def assert_unchanged(self, before, reason, allowed=()):
        after = snapshot(self.home)
        changed = {p for p in before.keys() | after.keys() if before.get(p) != after.get(p)} - set(allowed)
        if self.host_cache in changed:
            progress(f'Host cache changed: {self.host_cache.as_posix()}')
            changed.remove(self.host_cache)
        if changed:
            paths = ', '.join(ascii(p.as_posix()) for p in sorted(changed))
            raise AssertionError(f'{reason}: {paths}')

    def run(self, *args, command=SOURCE, expected=0, key=KEY, cwd=None):
        # Only command names and fixed test verbs reach the log, never the environment or argument list.
        verb = args[0] if args else 'menu'
        if verb == 'mcp':
            verb = ' '.join(args)  # fixed words of this test, no value of the user's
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
                if packed and args[-1:] == ('status',):
                    # Distinguish a slow launcher from a stalled tool probe without logging its output.
                    capture.seek(0)
                    lines = capture.read(16384).splitlines()
                    labels = (b'OpenCode', b'Cline', b'Kilo Code', b'Zed', b'Goose', b'Aider', b'Pi',
                              b'Open Interpreter', b'Codex CLI', b'Qwen Code', b'Crush', b'oh-my-pi',
                              b'Hermes Agent', b'OpenClaw', b'Factory Droid', b'Claude Code')
                    count = sum(any(line.startswith(b'    ' + name + b': ') for line in lines) for name in labels)
                    progress(f"Status: Tools header={b'  Tools:' in lines}, tool labels={count}")
                raise AssertionError(f'{label} exceeded 35s') from None
            capture.seek(0)
            output = capture.read().decode('utf-8', errors='replace')
        progress(f'end {label}: exit {process.returncode} in {time.monotonic() - started:.1f}s')
        if KEY in output or (key and key in output):
            raise AssertionError('A command printed the dummy key')
        if process.returncode != expected:
            detail = '' if packed else f': {ascii(output)}'
            raise AssertionError(f'{label}: expected {expected}, got {process.returncode}{detail}')
        return output

    def expect_refusal(self, *args, expected=1, key=KEY, command=SOURCE):
        before = snapshot(self.home)
        output = self.run(*args, expected=expected, key=key, command=command)
        self.assert_unchanged(before, 'Changed files on refusal')
        return output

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
    # Running the source script directly, hints name it. A wrapper's TF_CMD still wins.
    help_text = profile.run('--help')
    assert 'status' in help_text and '.\\install.ps1 setup' in help_text and '  tf ' not in help_text, help_text
    profile.expect_refusal('bad tool', expected=2)
    profile.expect_refusal('opencode', '--model', expected=2)
    profile.env['TF_CMD'] = 'tensorfactory'
    try:
        no_key = profile.expect_refusal('opencode', '--yes', key='')
    finally:
        del profile.env['TF_CMD']
    assert 'tensorfactory login' in no_key, ascii(no_key)
    refused = profile.expect_refusal('opencode', '--yes', key='tf_invalid_test_key')
    assert '.\\install.ps1 login' in refused and 'tf login' not in refused, ascii(refused)
    profile.expect_refusal('opencode', '--model', MODEL, '--yes', key='tf_invalid_test_key')
    assert ('/v1/models', 401) in FixtureApi.calls
    models = profile.run('models', key='')
    assert MODEL in models and 'p95 6.5 s, 98.9% worked' in models and 'p95 2.25 s, 100% worked' in models, ascii(models)
    menu = profile.terminal('2\nqwen\n')
    assert 'Check for updates' not in menu, 'The source script offers to update itself'
    assert 'sandbox' not in menu, 'The source script offers sandboxes, and has no command for them'
    for word, line in (('auth', 'Sign in   .\\install.ps1 login'), ('logni', 'Did you mean   .\\install.ps1 login'),
                       ('opencod', 'Did you mean   .\\install.ps1 setup opencode'),
                       ('constantinople', 'See them all   .\\install.ps1 --help')):
        out = profile.expect_refusal(word, expected=2)
        assert f'{word} is not a command.' in out and line in out, ascii(out)
    assert "I don't know the tool 'opencod'" in profile.expect_refusal('setup', 'opencod', expected=2)
    for two in ('uninstall remove', 'setup status', 'remove feedback', 'opencode cline'):
        assert f'{two} is not a command.' in profile.expect_refusal(two, '--yes', expected=2)
    assert 'Set up TensorFactory' in menu and MODEL in menu
    seed_configs(profile)
    credentials = [profile.home / TARGETS['cline'], profile.home / '.cline/data/secrets.json',
                   profile.home / 'Local/hermes/.env']
    if os.name != 'nt':
        for file in credentials:
            file.chmod(0o640)  # Not the umask default and not owner-only.
    # On Windows the fixtures keep their inherited, unprotected DACL.
    permissions = {file: file_security(file) for file in credentials}
    for value in permissions.values():
        # Restoring an owner-only descriptor would prove nothing: start from a broader one.
        assert (value[1] != 0o600) if os.name != 'nt' else not value[1], 'Fixture permissions are already private'
    check_rollback(profile, permissions)
    # A bad second tool must not leave behind the first tool's settings or a new key.
    qwen = profile.home / TARGETS['qwen']
    original_qwen = qwen.read_bytes()
    qwen.write_bytes(b'{"modelProviders":')
    profile.expect_refusal('opencode', 'qwen', '--yes')
    qwen.write_bytes(original_qwen)
    # An empty root flow map has no block context to append to: refuse before any write.
    omp = profile.home / TARGETS['omp']
    original_omp = omp.read_bytes()
    omp.write_bytes(b'# managed elsewhere\r\n\r\n  {}\r\n')
    profile.expect_refusal('opencode', 'omp', '--yes')
    omp.write_bytes(original_omp)
    original = snapshot(profile.home)
    args = (*TARGETS, '--yes', '--model', MODEL)
    output = profile.run(*args)
    assert 'Undo: .\\install.ps1 uninstall opencode' in output and 'Undo: tf ' not in output, ascii(output)
    for line in (f'OpenCode set up with 4 models, starts with {MODEL}.', f'Cline set up with {MODEL}.',
                 f'Hermes Agent set up with {MODEL}.', f'Factory Droid set up with 3 models, starts with {MODEL}.',
                 f'Claude Code set up with 3 models, starts with {MODEL}.'):
        assert line in output, f'Setup output lacks {line!r}'
    assert 'Pick a model with /model.' in output and 'Pick one in Droid under Custom Models' in output
    check_configs(profile)
    profile.check_privacy()
    installed = snapshot(profile.home)
    profile.run(*args)
    # The same command again takes ours out and puts it back: the same bytes, except the time Cline's entry
    # was last changed, and so its record.
    stamped = [Path(TARGETS['cline'])] + [(profile.state / 'installs/cline' / name).relative_to(profile.home)
                                          for name in ('manifest.json', 'manifest.sha256')]
    profile.assert_unchanged(installed, 'Repeated setup changed existing files', allowed=stamped)
    profile.check_privacy()
    check_configs(profile)
    previous = len(FixtureApi.calls)
    status = profile.run('status', key='')
    assert status.count(MODEL) == len(TARGETS), status
    for line in ('Kilo Code: set up with 4 models on ', f', starts with {MODEL}', f'Codex CLI: set up with {MODEL} on ',
                 'Claude Code: set up with 3 models on '):
        assert line in status, f'Status lacks {line!r}'
    assert len(FixtureApi.calls) == previous, 'status must be offline'
    profile.expect_refusal('remove')
    profile.expect_refusal('opencode', '--uninstall')
    check_recovery(profile)
    profile.run('remove', '--yes', key='')
    assert not profile.state.exists(), 'Saved credentials or state survived remove'
    profile.assert_unchanged(original, 'Original files were not restored byte-for-byte')
    # Hermes was repaired by doctor in between: its record must still carry the first original permissions.
    assert_security(permissions, 'Undo did not restore credential file permissions')
    assert not any(path.endswith('keys/self') for path, _ in FixtureApi.calls), 'Revoked a user-provided key'
    kind = 'Windows ACLs' if os.name == 'nt' else 'POSIX modes'
    print(f'All {len(TARGETS)} tools: config, {kind}, repeat setup, offline status, recovery and byte-exact undo passed')


def check_rollback(profile, permissions):
    # A user's own saved key (same value) and credential configs keep their modes or DACLs
    # when a write fails mid-commit: rollback restores bytes and permissions.
    key = profile.state / 'api_key'
    key.parent.mkdir(parents=True)
    key.write_text(KEY, encoding='utf-8')
    if os.name != 'nt':
        key.chmod(0o640)
    expected = {**permissions, key: file_security(key)}
    # Commit order follows the tools named: the key and Cline's files are written first. The failing
    # file is itself a credential target: on Windows its DACL is hardened before its bytes are replaced,
    # so rollback must also undo that. (POSIX blocks the folder, so Hermes' config.yaml fails first.)
    with commit_blocked(profile.home / 'Local/hermes/.env'):
        profile.expect_refusal('cline', 'hermes', '--yes', '--model', MODEL)
    assert_security(expected, 'Rollback did not restore permissions')
    shutil.rmtree(profile.state)


def check_recovery(profile):
    for relative in ('opencode/manifest.json', 'opencode/backup/1'):
        file = profile.state / 'installs' / relative
        original = file.read_bytes()
        file.write_bytes(original[:-1])
        profile.expect_refusal('remove', '--yes')
        profile.expect_refusal('opencode', '--yes')
        file.write_bytes(original)
    config = profile.home / TARGETS['crush']
    original = config.read_bytes()
    config.write_bytes(original.replace(b'model small', b'model  small'))
    profile.expect_refusal('remove', '--yes')
    config.write_bytes(original)
    # One file of each pair is gone; its sibling still holds the key or default. One doctor run
    # must restore every value (checked below) and keep the first originals for byte-exact undo.
    for relative in (TARGETS['opencode'], TARGETS['hermes'], TARGETS['omp'],
                     'Roaming/Block/goose/config/custom_providers/tensorfactory.json'):
        (profile.home / relative).unlink()
    profile.run('doctor', '--yes', key='')
    assert ('/v1/chat/completions', 200) in FixtureApi.calls
    check_configs(profile)


def check_later_edits(profile):
    config = profile.xdg / 'opencode/opencode.json'
    original = config.read_bytes()
    config.write_bytes(b'{"model":"one","model":"two"}')
    profile.expect_refusal('opencode', '--yes')
    config.write_bytes(original)
    profile.run('opencode', 'cline', '--yes')
    current = json.loads(config.read_bytes())
    current.update(theme='nord', model='ollama/local')
    config.write_text(json.dumps(current), encoding='utf-8')
    providers = profile.home / TARGETS['cline']
    installed = providers.read_bytes()
    # The user pointed our inline key at another endpoint. Neither snapshot explains it:
    # refuse before any write and keep the record, instead of dropping or stranding the key.
    cline = json.loads(installed)
    cline['providers']['openai-compatible']['settings']['baseUrl'] = 'http://127.0.0.1:9/v1'
    providers.write_text(json.dumps(cline, indent=2), encoding='utf-8')
    profile.expect_refusal('cline', '--uninstall', '--yes')
    assert (profile.state / 'installs/cline/manifest.json').is_file()
    # Settings replaced by a leaf, or by a list that looks like our object, is not "the key was
    # deleted": our fields can't be found in it, so refuse and keep the record.
    for settings in (None, 'openai-compatible', [{'apiKey': KEY, 'baseUrl': profile.base}]):
        cline = json.loads(installed)
        cline['providers']['openai-compatible']['settings'] = settings
        providers.write_text(json.dumps(cline, indent=2), encoding='utf-8')
        profile.expect_refusal('cline', '--uninstall', '--yes')
        assert (profile.state / 'installs/cline/manifest.json').is_file()
    providers.write_bytes(installed)
    # Cline rewrites its file and stamps updatedAt on use. That metadata-only change must not
    # leave our endpoint and inline key behind; the user's stamp and other providers stay.
    cline = json.loads(installed)
    stamp = '2027-01-02T03:04:05.000Z'
    cline['providers']['openai-compatible']['updatedAt'] = stamp
    local = {'settings': {'provider': 'ollama', 'model': 'llama3'}, 'updatedAt': stamp}
    cline['providers']['ollama'] = local
    providers.write_text(json.dumps(cline, indent=2), encoding='utf-8')
    profile.run('opencode', 'cline', '--uninstall', '--yes')
    edited = json.loads(config.read_bytes())
    assert edited['theme'] == 'nord' and edited['model'] == 'ollama/local'
    assert edited['provider'] == json.loads(original)['provider']
    raw = providers.read_bytes()
    assert KEY.encode() not in raw and profile.base.encode() not in raw, 'Cline undo kept the endpoint or key'
    cline = json.loads(raw)
    assert cline['providers']['openai-compatible']['updatedAt'] == stamp and cline['providers']['ollama'] == local
    assert cline['providers']['anthropic']['settings']['apiKey'] == 'user-own-key'
    assert cline['lastUsedProvider'] == 'anthropic'
    assert read_json(profile.home / '.cline/data/secrets.json') == {'apiKey': 'user-own-key'}
    assert not (profile.state / 'installs/cline').exists(), 'Cline undo kept its setup record'
    assert not profile.state.exists(), 'Undoing every tool kept the key the installer saved'
    check_last_uninstall(profile, providers)


def check_last_uninstall(profile, providers):
    # The user saved the same key before setup, with broader permissions than ours.
    key = profile.state / 'api_key'
    key.parent.mkdir(parents=True)
    key.write_text(KEY, encoding='utf-8')
    if os.name != 'nt':
        key.chmod(0o640)
    original_key = file_security(key)
    assert (original_key[1] != 0o600) if os.name != 'nt' else not original_key[1], 'Key permissions are already private'
    # From the previous undo: openai-compatible keeps the user's stamp, and has no apiKey to restore.
    assert 'apiKey' not in read_json(providers)['providers']['openai-compatible'].get('settings', {})
    secrets = profile.home / '.cline/data/secrets.json'
    original_secrets = secrets.read_bytes()
    profile.run('cline', '--yes', '--model', MODEL)
    assert file_security(key) != original_key, 'Setup did not make the reused key private'
    # Cline's user removed only the inline key we added, then Cline restamped the entry.
    cline = read_json(providers)
    entry = cline['providers']['openai-compatible']
    assert entry['settings']['apiKey'] == KEY and entry['settings']['baseUrl'] == profile.base
    del entry['settings']['apiKey']
    stamp = '2027-02-03T04:05:06.000Z'
    entry['updatedAt'] = stamp
    studio = {'settings': {'provider': 'lmstudio', 'model': 'local'}, 'updatedAt': stamp}
    cline['providers']['lmstudio'] = studio
    providers.write_text(json.dumps(cline, indent=2), encoding='utf-8')
    # Undo of the last tool, not remove: the user's key stays with its own permissions.
    profile.run('cline', '--uninstall', '--yes', key='')
    raw = providers.read_bytes()
    assert KEY.encode() not in raw and profile.base.encode() not in raw, 'Cline undo kept the endpoint or key'
    cline = json.loads(raw)
    entry = cline['providers']['openai-compatible']
    assert entry['updatedAt'] == stamp and not {'apiKey', 'baseUrl'} & set(entry.get('settings', {}))
    assert cline['providers']['lmstudio'] == studio and cline['lastUsedProvider'] == 'anthropic'
    assert cline['providers']['anthropic']['settings']['apiKey'] == 'user-own-key'
    assert secrets.read_bytes() == original_secrets, 'Cline undo did not restore secrets.json'
    assert not (profile.state / 'installs').exists(), 'Cline undo kept its setup record'
    assert key.read_text(encoding='utf-8') == KEY, 'Undo changed or removed the user-saved key'
    assert_security({key: original_key}, 'Last-tool undo did not restore the saved key permissions')
    shutil.rmtree(profile.state)  # The login check expects no saved key.


def check_model_picks(profile):
    claude, qwen = profile.home / TARGETS['claude'], profile.home / TARGETS['qwen']
    originals = {file: file.read_bytes() for file in (claude, qwen)}
    # Claude Code refuses a model under 64,000 tokens and a key path cmd would change, writing nothing.
    assert 'at least 64,000 tokens' in profile.expect_refusal('claude', '--yes', '--model', SMALL)
    profile.env['XDG_CONFIG_HOME'] = str(profile.home / '100% config')
    try:
        assert 'reads the key with cmd' in profile.expect_refusal('claude', '--yes')
    finally:
        profile.env['XDG_CONFIG_HOME'] = str(profile.xdg)
    # No --model: the default skips the security model, the most popular one on the list.
    output = profile.run('claude', 'qwen', '--yes')
    assert f'Claude Code set up with 3 models, starts with {MODEL}.' in output, ascii(output)
    # The user picks another of our models in each. Undo still puts their old model back.
    settings = read_json(claude)
    settings['model'] = LONG + '[1m]'
    claude.write_text(json.dumps(settings, indent=2), encoding='utf-8')
    settings = read_json(qwen)
    settings['model']['name'] = SECURITY
    qwen.write_text(json.dumps(settings, indent=2), encoding='utf-8')
    profile.run('claude', 'qwen', '--uninstall', '--yes', key='')
    for file, original in originals.items():
        assert read_json(file) == json.loads(original), f'Undo after a model pick left {file.name} changed'
    assert not profile.state.exists()
    # The user's own key helper means they took Claude Code over: their values stay. In Qwen Code a model
    # that isn't ours stays, with the auth type it needs.
    # Claude Code reads the key file itself, so alone it needs no TENSORFACTORY_API_KEY hint.
    assert 'TENSORFACTORY_API_KEY' not in profile.run('claude', '--yes')
    profile.run('qwen', '--yes')
    mine = read_json(claude)
    mine['apiKeyHelper'] = 'type C:\\mine\\key'
    mine['model'] = 'opus'
    claude.write_text(json.dumps(mine), encoding='utf-8')
    settings = read_json(qwen)
    settings['model']['name'] = 'gpt-5'
    qwen.write_text(json.dumps(settings), encoding='utf-8')
    profile.run('claude', 'qwen', '--uninstall', '--yes', key='')
    assert read_json(claude) == mine, 'Undo changed settings the user took over'
    kept = read_json(qwen)
    assert kept['model']['name'] == 'gpt-5' and kept['security']['auth']['selectedType'] == 'openai'
    assert [m['id'] for m in kept['modelProviders']['openai']] == ['gpt-5']
    for file, original in originals.items():
        file.write_bytes(original)
    # Already on another gateway: switched to us, and theirs comes back, byte for byte when untouched and by
    # key after a later edit.
    gateway = json.loads(originals[claude])
    gateway['apiKeyHelper'] = 'type C:\\mine\\key'
    # The old gateway's secret header and model must not reach us, nor its cloud switches win over our URL.
    old = {'ANTHROPIC_BASE_URL': 'https://gateway.example', 'CLAUDE_CODE_USE_BEDROCK': '1', 'CLAUDE_CODE_USE_MANTLE': '1',
           'CLAUDE_CODE_USE_ANTHROPIC_AWS': '1', 'CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD': '1',
           'ANTHROPIC_CUSTOM_HEADERS': 'X-Gateway-Key: old-secret', 'ANTHROPIC_MODEL': 'their-model'}
    gateway['env'].update(old)
    claude.write_text(json.dumps(gateway, indent=2), encoding='utf-8')
    before = snapshot(profile.home)
    profile.run('claude', '--yes')
    switched = read_json(claude)['env']
    assert switched['ANTHROPIC_BASE_URL'] == profile.base.removesuffix('/v1')
    assert {name: switched[name] for name in old if name != 'ANTHROPIC_BASE_URL'} == dict.fromkeys(set(old) - {'ANTHROPIC_BASE_URL'}, '')
    profile.run('claude', '--uninstall', '--yes', key='')
    profile.assert_unchanged(before, 'Untouched undo did not bring the old gateway back byte for byte')
    profile.run('claude', '--yes')
    settings = read_json(claude)
    settings['theme'] = 'dark'
    claude.write_text(json.dumps(settings), encoding='utf-8')
    profile.run('claude', '--uninstall', '--yes', key='')
    assert read_json(claude) == {**gateway, 'theme': 'dark'}, 'Undo after an edit did not bring the old gateway back'
    claude.write_bytes(originals[claude])
    # A record from before model counts still shows and undoes byte for byte.
    before = snapshot(profile.home)
    profile.run('opencode', '--yes', '--model', MODEL)
    manifest = profile.state / 'installs/opencode/manifest.json'
    old = re.sub(rb',"models":\d+', b'', manifest.read_bytes())
    assert old != manifest.read_bytes()
    manifest.write_bytes(old)
    (manifest.parent / 'manifest.sha256').write_bytes(hashlib.sha256(old).hexdigest().encode())
    assert f'OpenCode: set up with {MODEL} on ' in profile.run('status', key='')
    profile.run('opencode', '--uninstall', '--yes', key='')
    profile.assert_unchanged(before, 'An old record did not undo byte for byte')


def check_again(profile):
    # The same command for a tool set up before: a model added since comes in, the start model and the user's
    # edit stay, --model changes the start, and undo still gives the original file back with the edit.
    config = profile.xdg / 'opencode/opencode.json'
    original = json.loads(config.read_bytes())
    profile.run('opencode', '--model', MODEL)
    edited = json.loads(config.read_bytes())
    edited['theme'] = 'nord'
    config.write_text(json.dumps(edited, indent=2), encoding='utf-8')
    # The list gives no size for the new model, so its entry has no limit.
    FixtureApi.extra = [{'id': 'acme/new-1', 'kind': 'language', 'capabilities': {'tools': True}}]
    try:
        archives = set(profile.xdg.glob('tensorfactory-backup.*'))
        output = profile.run('opencode')
        assert 'already set up' not in output and f'OpenCode set up with 5 models, starts with {MODEL}.' in output, ascii(output)
        # The new setup backs up the edited file itself; no older copy, which can hold a token, is left over.
        assert set(profile.xdg.glob('tensorfactory-backup.*')) == archives, 'A second run left a backup folder'
        again = json.loads(config.read_bytes())
        models = again['provider']['tensorfactory']['models']
        assert models['acme/new-1'] == {'name': 'acme/new-1'} and models[LONG]['limit'] == {'context': 1048576, 'output': 32000}
        assert again['model'] == 'tensorfactory/' + MODEL
        assert again['theme'] == 'nord'
        backup = profile.state / 'installs/opencode/backup/1'
        assert b'tensorfactory' not in backup.read_bytes(), 'The backup holds our settings'
        profile.run('opencode', '--model', LONG)
        again = json.loads(config.read_bytes())
        assert again['model'] == 'tensorfactory/' + LONG and again['theme'] == 'nord'
        # The user picks another of our models inside OpenCode: a run without --model keeps it.
        again['model'] = 'tensorfactory/' + MODEL
        config.write_text(json.dumps(again, indent=2), encoding='utf-8')
        assert f'starts with {MODEL}.' in profile.run('opencode')
        assert json.loads(config.read_bytes())['model'] == 'tensorfactory/' + MODEL
        assert b'tensorfactory' not in backup.read_bytes(), 'The backup holds our settings after a pick in the tool'
    finally:
        FixtureApi.extra = []
    profile.run('opencode', '--uninstall', '--yes', key='')
    assert json.loads(config.read_bytes()) == {**original, 'theme': 'nord'}, 'Undo after a second setup lost the original'
    assert not profile.state.exists()
    # Ours can't come out safely (an edited block): nothing changes, and it says why.
    crushrc = profile.home / TARGETS['crush']
    profile.run('crush', '--model', MODEL)
    installed = crushrc.read_bytes()
    crushrc.write_bytes(installed.replace(b'model small', b'model  small'))
    refused = profile.expect_refusal('crush')
    assert "isn't intact" in refused and 'Your setup from before is unchanged.' in refused, ascii(refused)
    crushrc.write_bytes(installed)
    profile.run('crush', '--uninstall', '--yes', key='')
    assert not profile.state.exists()


def check_keep(profile):
    claude = profile.home / TARGETS['claude']
    # A pick inside Claude Code (/model) stays on a run without --model.
    original = snapshot(profile.home)
    profile.run('claude', 'opencode', '--model', MODEL)
    settings = read_json(claude)
    settings['model'] = LONG + '[1m]'
    claude.write_text(json.dumps(settings, indent=2), encoding='utf-8')
    profile.run('claude')
    assert read_json(claude)['model'] == LONG + '[1m]', 'A second run dropped the model picked in Claude Code'
    # A second run that fails leaves every file and record of the setup from before as it was: a model too
    # small, a mistyped id, and a write that fails at the end.
    for args in (('opencode', 'claude', '--model', SMALL), ('claude', '--model', 'chat/typo')):
        refused = profile.expect_refusal(*args)
        assert 'Your setup from before is unchanged.' in refused, ascii(refused)
    assert "I don't know the model 'chat/typo'" in refused
    FixtureApi.extra = [{'id': 'acme/new-2', 'kind': 'language', 'context_length': 131072, 'capabilities': {'tools': True}}]
    try:
        with commit_blocked(claude):
            assert 'Your setup from before is unchanged.' in profile.expect_refusal('opencode', 'claude')
    finally:
        FixtureApi.extra = []
    profile.run('claude', 'opencode', '--uninstall', '--yes', key='')
    # The user rewrote Claude Code's file (its /model pick): it comes back by value, the rest byte for byte.
    picked = claude.relative_to(profile.home)
    profile.assert_unchanged(original, 'Undo after kept setups did not restore the originals', allowed=[picked])
    assert read_json(claude) == json.loads(original[picked]), 'Undo after a /model pick lost the original'
    # Doctor's repair backs up the edited file itself, so no older copy is left in a backup folder.
    config = profile.xdg / 'opencode/opencode.json'
    archives = set(profile.xdg.glob('tensorfactory-backup.*'))
    FixtureApi.extra = [{'id': 'acme/gone', 'kind': 'language', 'context_length': 131072, 'capabilities': {'tools': True}}]
    try:
        profile.run('opencode', '--model', 'acme/gone')
    finally:
        FixtureApi.extra = []
    edited = json.loads(config.read_bytes())
    edited['theme'] = 'solarized'
    config.write_text(json.dumps(edited), encoding='utf-8')
    assert 'acme/gone is no longer listed' in profile.run('doctor', '--yes', key='')
    assert set(profile.xdg.glob('tensorfactory-backup.*')) == archives, 'Doctor repair left a backup folder'
    profile.run('opencode', '--uninstall', '--yes', key='')
    first = json.loads(original[config.relative_to(profile.home)])
    assert json.loads(config.read_bytes()) == {**first, 'theme': 'solarized'}, 'Undo after a repair lost the original'
    config.write_bytes(original[config.relative_to(profile.home)])
    # Settings files with only spaces and line breaks count as empty, and come back as they were.
    goose = profile.home / TARGETS['goose'].replace('config.yaml', 'custom_providers/tensorfactory.json')
    goose.parent.mkdir(parents=True, exist_ok=True)
    for file in (claude, goose):
        file.write_bytes(b'  \r\n\n \t\n')
    before = snapshot(profile.home)
    profile.run('claude', 'goose', '--model', MODEL)
    assert read_json(claude)['model'] == MODEL and read_json(goose)['models'][0]['name'] == MODEL
    profile.run('claude', 'goose', '--uninstall', '--yes', key='')
    profile.assert_unchanged(before, 'Blank settings files did not come back byte for byte')
    goose.unlink()
    claude.write_bytes(original[claude.relative_to(profile.home)])
    assert not profile.state.exists()


def codex_writes(file):
    """What Codex 0.179.0 does to its file when the user picks a model in /model and trusts a folder: new keys and
    tables go before the comment that ends the last ones, so inside our blocks. See codex_writes in lib.sh."""
    text = file.read_bytes().decode()
    text = re.sub(r'(?m)^model = .*?(\r?)$', r'model = "gpt-6-sol"\1', text)
    text = re.sub(r'(?m)^(# <<< tensorfactory 1)', 'model_reasoning_effort = "high"\\n\\1', text)
    end = text.rindex('# <<<')
    file.write_bytes((text[:end] + '\n[projects."/tmp/x"]\ntrust_level = "trusted"\n' + text[end:]).encode())


def codex_drops(file, header):
    """Codex 0.180.0 takes a table out with every comment right above it, ours too. See codex_drops in lib.sh."""
    lines = file.read_bytes().decode().splitlines(True)
    first = [line.strip() for line in lines].index(header)
    last = first + 1
    while first and re.match(r'#|\s*$', lines[first - 1]):
        first -= 1
    while last < len(lines) and not re.match(r'\[|#|\s*$', lines[last]):
        last += 1
    file.write_bytes(''.join(lines[:first] + lines[last:]).encode())


def check_one_at_a_time(profile):
    """A second run waits for the first, gives up with a sentence, and goes on where the first one was killed."""
    file = profile.home / TARGETS['aider']
    file.write_bytes(b'auto-commits: false\n')
    env = {**profile.env, 'TENSORFACTORY_API_KEY': KEY}
    both = [subprocess.Popen([*SOURCE, 'setup', 'aider', '--yes', '--model', MODEL], cwd=profile.home, env=env, stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for _ in range(2)]
    assert [p.wait(timeout=35) for p in both] == [0, 0]
    profile.run('uninstall', 'aider', '--yes')
    assert file.read_bytes() == b'auto-commits: false\n', ascii(file.read_text())

    # the first run stands still at its first write
    held, script = profile.home / 'held', profile.home / 'hold.ps1'
    script.write_text('$global:testHeld, $testScript, $testWords = $args\n'
                      '[void](Set-PSBreakpoint -Command Write-PrivateFile -Action { [IO.File]::WriteAllText($testHeld, "1"); Start-Sleep 60 })\n'
                      '& $testScript @testWords\n')
    first = subprocess.Popen([*SHELL, script, held, ROOT / 'install.ps1', 'setup', 'aider', '--yes', '--model', MODEL], cwd=profile.home, env=env,
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(300):
            if held.exists():
                break
            time.sleep(0.1)
        assert held.exists(), 'the first run never wrote'
        assert 'Another TensorFactory setup is running. Wait until' in profile.expect_refusal('uninstall', 'aider', '--yes')
        assert 'Aider' in profile.run('status')
    finally:
        stop_command(first)
    held.unlink()
    script.unlink()
    profile.run('setup', 'aider', '--yes', '--model', MODEL)
    profile.run('uninstall', 'aider', '--yes')
    assert file.read_bytes() == b'auto-commits: false\n', ascii(file.read_text())


def check_codex_used(profile):
    """Settings the agent wrote into our blocks stay, and ours still come out."""
    folder = '[projects."/tmp/x"]\ntrust_level = "trusted"\n'
    for tool in ('codex', 'interpreter'):
        file = profile.home / TARGETS[tool]
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(b'approval_policy = "on-request"\n')
        profile.run('setup', tool, '--yes', '--model', MODEL)
        codex_writes(file)
        profile.run('setup', tool, '--yes', '--model', MODEL)
        assert file.read_text().count('model_provider = "tensorfactory"') == 1, ascii(file.read_text())
        profile.run('uninstall', tool, '--yes')
        want = 'model_reasoning_effort = "high"\napproval_policy = "on-request"\n\n' + folder
        assert file.read_text() == want, ascii(file.read_text())
        # Only /model was used, in a file that setup made: nothing is left to keep.
        file.unlink()
        profile.run('setup', tool, '--yes', '--model', MODEL)
        file.write_bytes(file.read_bytes().replace(MODEL.encode(), b'gpt-6-sol'))
        profile.run('uninstall', tool, '--yes')
        assert not file.exists(), ascii(file.read_text())
        # A comment of theirs in our block stays, above a table of theirs.
        profile.run('setup', tool, '--yes', '--model', MODEL)
        text = file.read_bytes().decode()
        end = text.rindex('# <<<')
        file.write_bytes((text[:end] + '# mine\n' + folder + text[end:]).encode())
        profile.run('uninstall', tool, '--yes')
        assert file.read_text() == '# mine\n' + folder, ascii(file.read_text())
        # The file began with a table, and Codex took it out since: the mark that ends our first block went with it.
        file.write_bytes(b'[mcp_servers.old]\ncommand = "echo"\n\n[mcp_servers.keep]\ncommand = "echo"\n')
        profile.run('setup', tool, '--yes', '--model', MODEL)
        codex_drops(file, '[mcp_servers.old]')
        profile.run('setup', tool, '--yes', '--model', MODEL)
        profile.run('uninstall', tool, '--yes')
        assert file.read_text() == '[mcp_servers.keep]\ncommand = "echo"\n', ascii(file.read_text())
        file.unlink()
        # The user's choice of provider stays with its model in any order, and so does a model once ours is gone.
        for theirs in ('model_provider = "ollama" # was "tensorfactory"\nmodel = "theirs"\n', 'model = "theirs"\nmodel_provider = "ollama"\n',
                       'model = "theirs"\n', ''):
            profile.run('setup', tool, '--yes', '--model', MODEL)
            text = re.sub(r'(?m)^(model_provider|model_context_window|harness) = .*\n', '', file.read_bytes().decode())
            file.write_bytes(re.sub(r'(?m)^model = .*\n', lambda _: theirs, text).encode())
            profile.run('uninstall', tool, '--yes')
            left = file.read_text() if file.exists() else ''
            assert left == theirs, ascii((theirs, left))
            file.unlink(missing_ok=True)
    # In doubt the file stays as it is: a text or list of several lines in our block, or a line of ours spelled another way.
    file = profile.home / TARGETS['codex']
    ours, table = 'model_provider = "tensorfactory"', '[model_providers.tensorfactory]'
    for old, new in ((ours, ours + '\nnotes = """\nmodel = mine\n\n[not a table]\n"""'), (ours, ours + "\nnotes = '''\nharness = x\n'''"),
                     (ours, '  ' + ours), (ours, '"model_provider" = "tensorfactory"'), (ours, 'notify = [\n  ["a"],\n]\n' + ours),
                     ('\nmodel = ', '\nx = [\n  ["a"],\n]\nmodel = '), ('\nmodel = ', '\nx = [["a"],\n  ["b"]]\nmodel = '),
                     ('\nmodel = ', '\n"model" = '), ('\nmodel = ', '\n  model = '), (table, '[model_providers."tensorfactory"]'),
                     (table, '[ model_providers.tensorfactory ]'), (table, '["model_providers".tensorfactory]'),
                     ('\nwire_api = ', '\nx = [ # mine\n  ["a"],\n]\nwire_api = ')):
        profile.run('setup', 'codex', '--yes', '--model', MODEL)
        good = file.read_bytes()
        file.write_bytes(good.replace(old.encode(), new.encode(), 1))
        changed = file.read_bytes()
        assert changed != good, new
        for words in (('uninstall', 'codex', '--yes'), ('setup', 'codex', '--yes', '--model', MODEL)):
            assert "isn't intact" in profile.expect_refusal(*words), new
            assert file.read_bytes() == changed, new
        file.write_bytes(good)
        profile.run('uninstall', 'codex', '--yes')
    # Outside our blocks such text is no reason, but with a mark missing the whole file is searched, and then it is.
    file.write_bytes(b'notes = """\n[x]\n"""\n')
    profile.run('setup', 'codex', '--yes', '--model', MODEL)
    good = file.read_bytes()
    for marks in (rb'(?m)^# <<<.*\n', rb'(?m)^# (>>>|<<<) tensorfactory 1.*\n', rb'(?m)^# (>>>|<<<) tensorfactory 2.*\n'):
        file.write_bytes(re.sub(marks, b'', good))
        changed = file.read_bytes()
        assert changed != good, marks
        assert "isn't intact" in profile.expect_refusal('uninstall', 'codex', '--yes') and file.read_bytes() == changed, marks
    file.write_bytes(good)
    codex_writes(file)
    profile.run('uninstall', 'codex', '--yes')
    assert b'notes = """\n[x]\n"""\n' in file.read_bytes(), ascii(file.read_text())
    file.unlink()
    # A table under ours outside our marks goes with ours: alone, Codex doesn't start with it. Spelled another way: refused.
    for name in ('[model_providers.tensorfactory.http_headers]', '[model_providers."tensorfactory".http_headers]'):
        file.write_bytes(b'approval_policy = "on-request"\n')
        profile.run('setup', 'codex', '--yes', '--model', MODEL)
        good = file.read_bytes()
        file.write_bytes(good + f'\n{name}\nmine = "1"\n'.encode())
        changed = file.read_bytes()
        if '"' in name:
            assert "isn't intact" in profile.expect_refusal('uninstall', 'codex', '--yes') and file.read_bytes() == changed, name
            file.write_bytes(good)
        assert ('as it was at' in profile.run('uninstall', 'codex', '--yes')) == ('"' not in name), name
        assert file.read_text().strip() == 'approval_policy = "on-request"', ascii(file.read_text())
    # The top block deleted by hand: another provider's model and context size are the user's.
    file.unlink()
    profile.run('setup', 'codex', '--yes', '--model', MODEL)
    theirs = 'model = "mine"\nmodel_context_window = 400000\n'
    text = re.sub(r'(?ms)^# >>> tensorfactory 1.*?^# <<< tensorfactory 1.*?\n', lambda _: theirs, file.read_bytes().decode())
    assert theirs in text and 'model_provider =' not in text, ascii(text)
    file.write_bytes(text.encode())
    profile.run('uninstall', 'codex', '--yes')
    assert file.read_text().strip() == theirs.strip(), ascii(file.read_text())
    file.unlink()
    # A byte order mark: none in the middle of the file, and byte for byte back.
    file.write_bytes(b'\xef\xbb\xbfapproval_policy = "on-request"\n')
    profile.run('setup', 'codex', '--yes', '--model', MODEL)
    assert b'\xef\xbb\xbf' not in file.read_bytes()[3:]
    profile.run('uninstall', 'codex', '--yes')
    assert file.read_bytes() == b'\xef\xbb\xbfapproval_policy = "on-request"\n'
    file.unlink()
    # What a person added to our own table goes with our lines, so a copy of the file is kept and named.
    for words in (('uninstall', 'codex', '--yes'), ('setup', 'codex', '--yes', '--model', MODEL)):
        profile.run('setup', 'codex', '--yes', '--model', MODEL)
        file.write_bytes(file.read_bytes().replace(b'wire_api', b'http_headers = { mine = "1" }\nwire_api'))
        changed = file.read_bytes()
        copy = re.search(r'as it was at (.+?config\.toml)\.', profile.run(*words).replace('\n', ''))
        assert copy and Path(copy.group(1)).read_bytes() == changed, words
        assert not file.exists() or b'http_headers' not in file.read_bytes(), words
    # A second setup that is refused wrote no copy, so it names none.
    codex_writes(file)
    file.write_bytes(b'profile = "mine"\n' + file.read_bytes())
    changed = file.read_bytes()
    assert ' at ' not in profile.expect_refusal('setup', 'codex', '--yes', '--model', MODEL) and file.read_bytes() == changed
    # Keys and tables are case-sensitive: Model isn't ours. remove says that the copies stay.
    file.write_bytes(changed.replace(b'profile = "mine"\n', b'').replace(b'\nmodel = ', b'\nModel = 1\nmodel = ', 1))
    assert 'copies named above stay' in profile.run('remove', '--yes')
    assert file.read_text().startswith('Model = 1\n'), ascii(file.read_text())
    file.unlink()
    # The copies are there before the file changes: the installer is killed at its first write after that.
    for words in (('uninstall', 'codex', '--yes'), ('setup', 'codex', '--yes', '--model', MODEL)):
        fresh = Profile(profile.home.parent / f'killed {words[0]}', profile.base)
        used, kill = fresh.home / TARGETS['codex'], fresh.home / 'kill.ps1'
        used.parent.mkdir()
        used.write_bytes(b'approval_policy = "on-request"\n')
        fresh.run('setup', 'codex', '--yes', '--model', MODEL)
        used.write_bytes(used.read_bytes().replace(b'wire_api', b'http_headers = { mine = "1" }\nwire_api'))
        changed = used.read_bytes()
        kill.write_text('$global:testFile, $testScript, $testWords = $args; $global:testWas = [IO.File]::ReadAllText($testFile)\n'
                        '[void](Set-PSBreakpoint -Command Write-PrivateFile -Action {\n'
                        '    if ([IO.File]::ReadAllText($testFile) -cne $testWas) { [Diagnostics.Process]::GetCurrentProcess().Kill() } })\n'
                        '& $testScript @testWords\n')
        killed = subprocess.run([*SHELL, kill, used, ROOT / 'install.ps1', *words], cwd=fresh.home, stdin=subprocess.DEVNULL,
                                env={**fresh.env, 'TENSORFACTORY_API_KEY': KEY}, capture_output=True, timeout=35)
        # A second setup writes the file last, so there is nothing left to be killed at.
        assert killed.returncode or words[0] == 'setup', ascii(killed.stdout + killed.stderr)
        assert used.read_bytes() != changed, ascii(killed.stdout + killed.stderr)
        copies = [p.read_bytes() for p in fresh.xdg.glob('tensorfactory-backup.*/**/*') if p.is_file()]
        assert changed in copies, f'{words[0]}: killed after the file changed, and there was no copy yet'
        assert words[0] == 'setup' or b'approval_policy = "on-request"\n' in copies, 'no copy of the original yet'
    # Open Interpreter gets only harness = "" from us: another harness and a context size are theirs, with our marks or without.
    file, theirs = profile.home / TARGETS['interpreter'], 'harness = "mine"\nmodel_context_window = 65536\n'
    for marks in (True, False):
        profile.run('setup', 'interpreter', '--yes', '--model', MODEL)
        text = re.sub(r'(?m)^harness = .*\n', lambda _: theirs, file.read_bytes().decode())
        file.write_bytes((text if marks else re.sub(r'(?m)^# (>>>|<<<) tensorfactory.*\n', '', text)).encode())
        profile.run('uninstall', 'interpreter', '--yes')
        assert file.read_text() == theirs, ascii((marks, file.read_text()))
        file.unlink()
    file = profile.home / TARGETS['codex']
    profile.run('mcp', 'codex')
    good = file.read_bytes()
    for name in (b'[mcp_servers."tensorfactory"]', b'[ mcp_servers.tensorfactory ]'):
        file.write_bytes(good.replace(b'[mcp_servers.tensorfactory]', name))
        assert file.read_bytes() != good
        for words in (('mcp', '--uninstall', '--yes'), ('mcp', 'codex')):
            assert "isn't intact" in profile.expect_refusal(*words), (name, words)
    # A server of theirs with a dot in its name isn't ours.
    for name in (b'"tensorfactory.x"', b"'tensorfactory.x'"):
        theirs = b'\n[mcp_servers.' + name + b']\ncommand = "echo"\n'
        file.write_bytes(good + theirs)
        assert 'Keeping a copy' not in profile.run('mcp', 'codex'), name
        assert file.read_bytes().count(b'[mcp_servers.tensorfactory]') == 1, name
        profile.run('mcp', '--uninstall', '--yes')
        assert file.read_text().strip() == theirs.decode().strip(), ascii(file.read_text())
        file.unlink()
        profile.run('mcp', 'codex')
        assert file.read_bytes() == good
    # A tool the user always allows: Codex saves it in a table under ours, wherever it is.
    allowed = b'\n[mcp_servers.mine]\ncommand = "echo"\n\n[mcp_servers.tensorfactory.tools.run_code]\napproval_mode = "approve"\n'
    file.write_bytes(good + allowed)
    assert 'a tool you always allow, is only in that copy' in profile.run('mcp', 'codex').replace('\n', ' ')
    assert file.read_text().count('[mcp_servers.tensorfactory') == 1 and '[mcp_servers.mine]' in file.read_text(), ascii(file.read_text())
    file.write_bytes(good + allowed)
    profile.run('mcp', '--uninstall', '--yes')
    assert file.read_text().strip() == '[mcp_servers.mine]\ncommand = "echo"', ascii(file.read_text())
    file.unlink()
    profile.run('mcp', 'codex')
    codex_writes(file)
    profile.run('mcp', 'codex')
    profile.run('mcp', '--uninstall', '--yes')
    assert file.read_text().strip() == folder.strip(), ascii(file.read_text())
    file.unlink()
    print('Codex and Open Interpreter: their own settings in our blocks stay')


# Claude Code's stand-in: it keeps its servers in ~/.claude.json as the real one does, and refuses a name it has. The entry
# comes on its input. Windows PowerShell 5.1 puts a byte order mark before it on a UTF-8 console, which the real one
# (2.1.358) skips.
FAKE_CLAUDE = """import json, os, sys
path = os.path.join(os.environ['USERPROFILE'], '.claude.json')
config = json.load(open(path)) if os.path.exists(path) else {'mcpServers': {}}
servers = config['mcpServers']
if sys.argv[1:] == ['mcp', 'remove', '-s', 'user', 'tensorfactory']:
    if 'tensorfactory' not in servers:
        sys.exit('No MCP server named "tensorfactory" in user scope')
    del servers['tensorfactory']
elif sys.argv[1:] == ['mcp', 'add-json', '-s', 'user', 'tensorfactory', '-'] and 'tensorfactory' not in servers:
    servers['tensorfactory'] = json.loads(sys.stdin.buffer.read().decode('utf-8-sig'))
else:
    sys.exit('stand-in refused: ' + repr(sys.argv[1:]))
json.dump(config, open(path, 'w'))
"""


def check_mcp(profile, root):
    folder = root / 'claude'
    folder.mkdir()
    (folder / 'fake.py').write_text(FAKE_CLAUDE)
    if os.name == 'nt':
        (folder / 'claude.cmd').write_text(f'@"{sys.executable}" "%~dp0fake.py" %*\r\n')
    else:
        (folder / 'claude').write_text(f'#!/bin/sh\nexec "{sys.executable}" "{folder}/fake.py" "$@"\n')
        (folder / 'claude').chmod(0o755)
    claude, codex = profile.home / '.claude.json', profile.home / '.codex/config.toml'
    cursor, vscode = profile.home / '.cursor/mcp.json', profile.home / 'Roaming/Code/User/mcp.json'
    claude.write_text('{"mcpServers": {"mine": {"command": "x"}}}')

    def entry():
        servers = json.loads(claude.read_text())['mcpServers']
        assert servers['mine'] == {'command': 'x'}, 'Claude Code lost the server the user made'
        return servers.get('tensorfactory')
    codex.parent.mkdir(exist_ok=True)
    codex.write_bytes(b'approval_policy = "on-request"   # mine\r\n')
    cursor.parent.mkdir(exist_ok=True)
    cursor.write_bytes(b'{ "mcpServers": { "mine": { "command": "x" } } }\r\n')
    original = snapshot(profile.home)

    assert 'Claude Code isn\'t on this computer' in profile.expect_refusal('mcp', 'claude', 'cursor')
    path = profile.env['PATH']
    profile.env['PATH'] = os.pathsep.join((str(folder), path))
    assert "I don't know the assistant 'emacs'" in profile.expect_refusal('mcp', 'emacs', expected=2)
    profile.expect_refusal('cline', 'mcp', expected=2)
    assert 'mcp claude, codex, cursor or vscode' in profile.expect_refusal('mcp', '--yes')
    out = profile.run('mcp', 'claude-code', 'codex', 'cursor', 'vscode')
    assert 'VS Code is connected to TensorFactory.' in out and 'mcp --uninstall claude' in out and 'TENSORFACTORY_API_KEY' in out, ascii(out)
    url, bearer = 'https://tensorfactory.ai/mcp', {'Authorization': 'Bearer ${env:TENSORFACTORY_API_KEY}'}
    assert entry() == {'type': 'http', 'url': url, 'headers': {'Authorization': 'Bearer ${TENSORFACTORY_API_KEY}'}}, entry()
    assert json.loads(cursor.read_text())['mcpServers'] == {'mine': {'command': 'x'}, 'TensorFactory': {'url': url, 'headers': bearer}}
    assert json.loads(vscode.read_text()) == {'servers': {'tensorfactory': {'type': 'http', 'url': url, 'headers': bearer}}}
    text = codex.read_text()
    assert f'[mcp_servers.tensorfactory]\nurl = "{url}"\nbearer_token_env_var = "TENSORFACTORY_API_KEY"\n' in text, ascii(text)
    assert "Claude Code's MCP servers: connected on " in profile.run('status', key='')
    connected = snapshot(profile.home)
    profile.run('mcp', 'claude', 'codex', 'cursor', 'vscode')
    profile.assert_unchanged(connected, 'A second mcp changed files')

    # Codex holds a setup and our MCP server in one file: each comes out on its own.
    profile.run('setup', 'codex', '--yes', '--model', MODEL)
    profile.run('uninstall', '--yes')
    text = codex.read_text()
    assert '[mcp_servers.tensorfactory]' in text and 'model_providers' not in text, ascii(text)
    assert 'TensorFactory' in cursor.read_text() and entry(), 'uninstall without a name took out the MCP servers too'
    assert (profile.state / 'api_key').exists(), 'The key went while an assistant needs it'
    profile.expect_refusal('mcp', '--uninstall', 'cursor')
    profile.run('mcp', '--uninstall', 'cursor', '--yes')
    assert entry() and 'TensorFactory' not in cursor.read_text()
    profile.run('mcp', '--uninstall', '--yes')
    assert not entry() and not profile.state.exists(), 'mcp --uninstall left something'
    assert 'Nothing to do.' in profile.run('mcp', '--uninstall', '--yes')

    # The question ticks the ones it finds and doesn't have yet; remove takes them out with everything else.
    profile.run('mcp', 'codex')
    out = profile.terminal('\n', 'mcp')
    assert 'Cursor is connected' in out and 'Claude Code is connected' in out, ascii(out)
    assert 'Codex CLI is connected' not in out and 'VS Code is connected' not in out, ascii(out)
    profile.run('remove', '--yes')
    assert not entry() and not profile.state.exists(), 'remove left something'
    profile.assert_unchanged(original, 'mcp and its undo did not give the files back')

    # The user's own server of that name in Claude Code stops the command and stays.
    before, theirs = claude.read_text(), {'url': 'https://example.com/mine'}
    own = json.dumps({'mcpServers': {'mine': {'command': 'x'}, 'tensorfactory': theirs}})
    claude.write_text(own)
    assert 'claude mcp add-json failed' in profile.expect_refusal('mcp', 'claude', 'cursor')
    profile.run('mcp', '--uninstall', 'claude', '--yes')
    assert entry() == theirs, 'Removed the server the user made'
    # Put in the place of ours later, it stays too, also with our address and the user's own way to sign in.
    for theirs in (theirs, {'url': url, 'headers': {'Authorization': 'Bearer mine'}}, {'url': url, 'headersHelper': 'my-helper'},
                   {'url': url, 'headers': {'Authorization': 'Bearer ${TENSORFACTORY_API_KEY}', 'X-Mine': '1'}}):
        claude.write_text(before)
        profile.run('mcp', 'claude')
        claude.write_text(json.dumps({'mcpServers': {'mine': {'command': 'x'}, 'tensorfactory': theirs}}))
        assert 'claude mcp add-json failed' in profile.expect_refusal('mcp', 'claude')
        assert "isn't ours any more, so it stays" in profile.run('mcp', '--uninstall', '--yes')
        assert entry() == theirs and not profile.state.exists(), 'Undo removed the server the user made later'
    claude.write_text(before)

    # Codex took our server out itself (codex mcp remove), and our marks beside it with it: all of ours still comes out.
    text = codex.read_bytes()
    header = '[mcp_servers.tensorfactory]'
    does = {'setup': ('setup', 'codex', '--yes', '--model', MODEL), 'mcp': ('mcp', 'codex'), 'remove': ('remove', '--yes'),
            'undo setup': ('uninstall', 'codex', '--yes'), 'undo mcp': ('mcp', '--uninstall', 'codex', '--yes')}
    for before_it, after_it in ((('mcp',), ('undo mcp',)), (('setup', 'mcp'), ('undo setup', 'undo mcp')),
                                (('mcp', 'setup'), ('undo mcp', 'undo setup')), (('setup', 'mcp'), ('remove',))):
        for step in before_it:
            profile.run(*does[step])
        codex_drops(codex, header)
        for step in after_it:
            profile.run(*does[step])
        assert codex.read_bytes() == text and not profile.state.exists(), ascii((before_it, after_it, codex.read_bytes()))
    # Their own server in the place of ours stays: by codex mcp add, or with our address and their own key variable.
    for theirs in ('url = "https://example.com/mine"\n', f'url = "{url}"\nbearer_token_env_var = "MINE"\n'):
        profile.run('mcp', 'codex')
        codex_drops(codex, header)
        codex.write_bytes(codex.read_bytes().replace(b'# <<<', f'{header}\n{theirs}# <<<'.encode()))
        assert 'already has a server named tensorfactory' in profile.expect_refusal('mcp', 'codex')
        assert "in Codex CLI isn't ours any more, so it stays" in profile.run('mcp', '--uninstall', 'codex', '--yes')
        assert codex.read_text().endswith(f'{header}\n{theirs}') and '# <<<' not in codex.read_text(), ascii(codex.read_text())
        codex.write_bytes(text)

    # Cursor and VS Code: a server of our name that is theirs stays, there before or changed since.
    vscode.parent.mkdir(parents=True, exist_ok=True)
    kept = cursor.read_bytes()
    for name, file, own in (('cursor', cursor, {'mcpServers': {'TensorFactory': {'url': 'u'}}}), ('vscode', vscode, {'servers': {'tensorfactory': {'url': 'u'}}})):
        file.write_text(json.dumps(own))
        assert 'already has a server named tensorfactory' in profile.expect_refusal('mcp', name)
        assert json.loads(file.read_text()) == own, 'Replaced the server the user made'
        file.write_text('{}')
        profile.run('mcp', name)
        changed = file.read_text().replace(url, 'https://example.com/mine')
        file.write_text(changed)
        assert 'already has a server named tensorfactory' in profile.expect_refusal('mcp', name)
        assert "isn't ours any more, so it stays" in profile.run('mcp', '--uninstall', name, '--yes')
        assert file.read_text() == changed and not profile.state.exists(), 'Undo changed the server the user edited'
    cursor.write_bytes(kept)
    vscode.unlink()

    # Claude Code refuses to take ours out: no success, and the record and the key stay for another try.
    profile.run('mcp', 'claude')
    works = (folder / 'fake.py').read_text()
    (folder / 'fake.py').write_text("import sys\nsys.exit('no luck')\n")
    for words in (('mcp', '--uninstall', 'claude', '--yes'), ('remove', '--yes')):
        assert "didn't take our server out: no luck" in profile.expect_refusal(*words)
        assert (profile.state / 'api_key').exists() and (profile.state / 'installs/mcp-claude/manifest.json').exists()
    (folder / 'fake.py').write_text(works)
    profile.run('remove', '--yes')
    assert not entry() and not profile.state.exists(), 'remove left something'

    # Codex: a second definition of the server, or of a table written on one line, would stop it from starting.
    for form in ('[mcp_servers]\ntensorfactory = { url = "u" }', 'mcp_servers.tensorfactory.url = "u"',
                 '[ mcp_servers . "tensorfactory" ]\nurl = "u"', 'mcp_servers = { docs = { url = "u" } }'):
        codex.write_text(form + '\n')
        assert 'already has a server named tensorfactory' in profile.expect_refusal('mcp', 'codex')
    codex.write_bytes(text)

    # A Claude Code that refuses leaves no record, and nothing of the others.
    (folder / 'fake.py').write_text("import sys\nsys.exit('no luck')\n")
    assert 'claude mcp add-json failed: no luck' in profile.expect_refusal('mcp', 'claude', 'cursor')
    profile.env['PATH'] = path
    print('mcp: four assistants, repeat, status, undo, remove and refusals passed')


def check_login(profile):
    assert 'TEST-1' in profile.terminal('\n', 'login')
    assert (profile.state / 'api_key').read_text() == KEY
    speed = profile.run('speedtest', '--model', MODEL, key='')
    assert '2 completed runs' in speed, 'Interrupted stream affected the speed test'
    profile.run('remove', '--yes', key='')
    assert FixtureApi.calls.count(('/v1/keys/self', 204)) == 1
    assert not profile.state.exists()


def check_sandbox_menu(profile, root, answer):
    """The menu's sandbox rows run the package again: a stand-in answers and writes down what it was asked."""
    asked = root / 'asked'
    box = root / 'box.py'
    box.write_text(f'''import json, sys
words = sys.argv[2:]
with open({str(asked)!r}, 'a') as f: f.write(' '.join(words) + '|')
price = {{}} if 'no-price' in sys.argv[0] else {{'price_per_hour_usd': 0.135}}
if words == ['settings', '--json']: print(json.dumps({{'size': 'm', **price}}))
if words == ['list', '--json']: print(json.dumps({{'sandboxes': [
    {{'id': 'sbx_1', 'name': 'my box', 'status': 'running', 'price_per_hour_usd': 0.135}},
    {{'id': 'sbx_2', 'name': None, 'status': 'stopped', 'price_per_hour_usd': 0.068}},
    {{'id': 'sbx_3', 'name': 'old', 'status': 'running'}}]}}))
if words[:2] == ['run', '--size']: sys.exit(7)
''', encoding='utf-8')
    no_price = root / 'no-price.py'
    no_price.write_bytes(box.read_bytes())
    profile.env.update(TF_NODE=sys.executable, TF_BIN=str(no_price))
    out = answer('2\ny\n', expected=1)
    assert "didn't say what a sandbox costs, so nothing was started" in out, ascii(out)
    assert asked.read_text() == 'settings --json|', asked.read_text()
    profile.env['TF_BIN'] = str(box)
    if os.name == 'nt':   # the Python package says what can open a terminal here, before it asks anything
        asked.unlink()
        profile.env.update(TF_WRAPPER='pypi', TF_PYTHON=sys.executable)
        assert 'Start it?' not in answer('2\n') and asked.read_text() == 'run|', asked.read_text()
        profile.env['TF_WRAPPER'] = 'npm'
        del profile.env['TF_PYTHON']
    for keys, code, words, says in (
            ('3\n3\n1\n', 0, 'list --json|run --in sbx_3|', '3) old (running)'),
            ('2\ny\n', 7, 'settings --json|run --size m|', 'of size m costs $0.135 an hour while it runs'),
            ('2\nn\n', 0, 'settings --json|', 'Nothing started.'),
            ('3\n1\n1\n', 0, 'list --json|run --in sbx_1|', '1) my box (running, $0.135 an hour)'),
            ('3\n1\n2\n', 0, 'list --json|stop sbx_1|', 'until it is deleted, which can be 7 days after it was made'),
            ('3\n2\n1\n', 0, 'list --json|run --in sbx_2|', 'starts it again, $0.068 an hour'),
            ('3\n2\n2\ny\n', 0, 'list --json|rm sbx_2|', 'Delete sbx_2 and its files? [y/N]'),
            ('3\n2\n2\n\n', 0, 'list --json|', 'Kept it.')):
        asked.unlink(missing_ok=True)
        out = answer(keys, expected=code)
        assert says in out and asked.read_text() == words, ascii((keys, out, asked.read_text()))


def fake_npm(folder, log, root, package, fail=False):
    """npm on PATH that records its arguments, names root as its global folder and installs 0.5.0 (or fails)."""
    for old in folder.glob('npm*'):
        old.unlink()
    if os.name == 'nt':
        install = 'exit /b 1' if fail else f'>"{package}" echo {{"version":"0.5.0"}}'
        text = f'@echo off\r\n>>"{log}" echo %*\r\nif "%~1"=="root" echo {root}\r\nif "%~1"=="install" {install}\r\n'
        (folder / 'npm.cmd').write_bytes(text.encode('ascii'))
        return
    install = 'exit 1' if fail else f"""printf '{{"version":"0.5.0"}}' > '{package}'"""
    script = folder / 'npm'
    script.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >> '{log}'\n"
                      f"case $1 in root) printf '%s\\n' '{root}' ;; install) {install} ;; esac\n", encoding='utf-8')
    script.chmod(0o755)


def check_update(profile, root, origin):
    assert "doesn't update itself" in profile.run('update', key='')
    profile.expect_refusal('update', 'opencode', expected=2)
    # A copy of the script where npm puts global packages, and an npm that answers for that folder.
    modules = root / 'npm global/node_modules'
    package = modules / 'tensorfactory'
    package.mkdir(parents=True)
    # For a cmdlet that install.ps1 does not import, Windows PowerShell looks through every module on the computer, 20 s on
    # the CI machine. In this copy it finds none, so a missing import fails here.
    strict = b"$PSModuleAutoLoadingPreference = 'None'\n" if Path(SHELL[0]).name.lower() == 'powershell.exe' else b''
    (package / 'install.ps1').write_bytes(strict + (ROOT / 'install.ps1').read_bytes())
    shutil.copytree(ROOT / 'windows', package / 'windows')
    manifest = package / 'package.json'
    manifest.write_text('{"version":"0.4.1"}', encoding='utf-8')
    tools, log = root / 'fake npm', root / 'npm calls.txt'
    tools.mkdir()
    command = [*SHELL, package / 'install.ps1']
    saved = dict(profile.env)
    profile.env.update(TF_WRAPPER='npm', TF_VERSION='0.4.1', TF_UPDATE_URL=origin + '/npm/tensorfactory/latest',
                       PATH=str(tools) + os.pathsep + profile.env['PATH'])

    def calls():
        return log.read_text(encoding='utf-8').split() if log.exists() else []

    def answer(text, *args, expected=0):
        tty = root / 'update answers'
        tty.write_text(text, encoding='utf-8')
        profile.env['TF_TTY_IN'] = str(tty)
        try:
            return profile.run(*args, command=command, key='', expected=expected)
        finally:
            del profile.env['TF_TTY_IN']

    try:
        fake_npm(tools, log, modules, manifest)
        for newest in ('0.4.1', '0.4.0'):
            FixtureApi.newest = newest
            assert 'You have the newest version, 0.4.1.' in profile.run('update', command=command, key='')
        menu = answer('10\n')
        assert '10) Check for updates (you have 0.4.1)' in menu and 'You have the newest version, 0.4.1.' in menu, ascii(menu)
        check_sandbox_menu(profile, root, answer)
        FixtureApi.newest = '0.5.0'
        # No terminal and no --yes, then a declined question: the command to run, nothing installed.
        out = profile.run('update', command=command, key='')
        assert 'Version 0.5.0 is out. You have 0.4.1.' in out and 'Update with: npm install -g tensorfactory@latest' in out
        out = answer('n\n', 'update')
        assert 'Update now? [Y/n]' in out and 'Update with: npm install -g tensorfactory@latest' in out, ascii(out)
        assert 'install' not in calls(), 'Updated without being asked'
        # npm fails: the package stays as it was.
        fake_npm(tools, log, modules, manifest, fail=True)
        out = answer('\n', 'update', expected=1)
        assert "Couldn't update. Run: npm install -g tensorfactory@latest" in out, ascii(out)
        assert json.loads(manifest.read_bytes())['version'] == '0.4.1'
        fake_npm(tools, log, modules, manifest)
        out = profile.run('update', '--yes', command=command, key='')
        assert 'Updated to 0.5.0.' in out and json.loads(manifest.read_bytes())['version'] == '0.5.0', ascii(out)
        assert calls()[-3:] == ['install', '-g', 'tensorfactory@latest'], calls()
        # Started from npx's cache, or by a Python install: only how to update.
        npx = root / 'cache/_npx/1a2b/node_modules/tensorfactory'
        shutil.copytree(package, npx)
        assert 'Get it with: npx tensorfactory@latest' in profile.run('update', command=[*SHELL, npx / 'install.ps1'], key='')
        profile.env.update(TF_WRAPPER='pypi', TF_UPDATE_URL=origin + '/pypi/tensorfactory/json', TF_PYTHON='C:\\Py 3\\python.exe')
        out = profile.run('update', command=command, key='')
        assert 'Update with: "C:\\Py 3\\python.exe" -m pip install --upgrade tensorfactory' in out, ascii(out)
        profile.env['TF_UPDATE_URL'] = origin + '/registry-down'
        assert "Couldn't look for updates. Check your connection." in profile.run('update', command=command, key='', expected=1)
    finally:
        profile.env.clear()
        profile.env.update(saved)
        FixtureApi.newest = '0.5.0'
    print('update: newest, newer, npm install, npm failure, declined, no terminal, npx, pip and menu passed')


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
    # A new Windows PC blocks script files, and CI sets that policy for this suite. Without it the commands below prove less.
    blocked = subprocess.run([*SOURCE, '--help'], env=profile.env, stdin=subprocess.DEVNULL, capture_output=True, timeout=35)
    assert blocked.returncode and b'UnauthorizedAccess' in blocked.stdout + blocked.stderr, (
        'Scripts are allowed here. First run: Set-ExecutionPolicy Restricted -Scope CurrentUser')
    prefix, venv = root / 'npm package', root / 'python package'
    prefix.mkdir()
    profile.run('install', '--prefix', prefix, '--offline', '--no-audit', '--no-fund', '--ignore-scripts',
                tarball, command=[shutil.which('npm.cmd')], key='')
    uv = [shutil.which('uv')]
    profile.run('venv', '--offline', '--python', sys.executable, venv, command=uv, key='')
    profile.run('pip', 'install', '--offline', '--no-index', '--no-deps', '--python', venv / 'Scripts/python.exe',
                wheel, command=uv, key='')
    npm_version = json.loads((ROOT / 'packages/npm/package.json').read_bytes())['version']
    # Tools found only on PATH, as a command shim and as a script. Status must detect them without
    # running them or searching modules. The folder is disposable and outside the profile home.
    fake = root / 'fake tools'
    fake.mkdir()
    invoked = fake / 'invoked.txt'
    (fake / 'zed.cmd').write_bytes(b'@echo off\r\n>>"%~dp0invoked.txt" echo zed\r\nexit /b 1\r\n')
    (fake / 'goose.ps1').write_bytes(b"Add-Content -LiteralPath (Join-Path $PSScriptRoot 'invoked.txt') -Value goose\r\nexit 1\r\n")
    profile.env['PATH'] += os.pathsep + str(fake)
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
        status = profile.run('status', command=short, key='')
        for line in ('OpenCode: set up with 4 models on ', 'Zed: found, not set up', 'Goose: found, not set up',
                     'Aider: not found'):
            assert '    ' + line in status, f'Packed {suffix} status lacks {line!r}'
        assert not invoked.exists(), f'Packed {suffix} status ran a tool it only had to find'
        profile.expect_refusal('remove', key='', command=short)
        result = profile.run('remove', '--yes', command=short, key='')
        assert ('npm uninstall -g tensorfactory' if suffix == '.cmd' else 'pip uninstall tensorfactory') in result
        profile.assert_unchanged(original, f'Packed {suffix} did not restore original files')
        print(f'Packed {suffix} aliases: version, help, sandbox, setup, status and remove passed')

    # npx checks local commands first. Run the installed shim by name, not the .tgz as a command.
    npx = [shutil.which('npx.cmd')]
    assert (prefix / 'node_modules/.bin/tensorfactory.cmd').is_file(), 'Missing local npx command'
    status = profile.run('--offline', '--yes', 'tensorfactory', 'status', command=npx, key='', cwd=prefix)
    assert 'Set it up with: npx tensorfactory setup' in status, 'Unexpected npx status hint'
    # Outside the install prefix, require the explicit packaged command from the isolated npm cache.
    usage = profile.run('--offline', '--yes', f'--package={tarball}', '--', 'tensorfactory', '--help', command=npx, key='')
    assert 'npx tensorfactory sandbox --help' in usage, 'Unexpected npx help hint'
    assert not invoked.exists(), 'A packed command ran a PATH-only tool'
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
            check_model_picks(isolated)
            check_again(isolated)
            check_keep(isolated)
            check_login(isolated)
            check_update(isolated, root, url.removesuffix('/v1'))
            check_mcp(Profile(root / 'mcp', url), root)
            check_codex_used(Profile(root / 'used', url))
            check_one_at_a_time(Profile(root / 'one', url))
    finally:
        progress('Stopping loopback')
        server.shutdown()
        thread.join()
faulthandler.cancel_dump_traceback_later()
print('Smoke suite complete')
