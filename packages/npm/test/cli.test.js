'use strict';
const { test } = require('node:test');
const assert = require('node:assert');
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

const bin = path.join(__dirname, '..', 'bin', 'tensorfactory.js');
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), 'tf-cli-'));
// Loaded with node -r: the CLI then takes the Windows branches on any OS.
const asWindows = path.join(tmp(), 'as-windows.js');
fs.writeFileSync(asWindows, "Object.defineProperty(process, 'platform', { value: 'win32' });\n");
// On Windows the bin never runs install.sh, so the tests of what install.sh prints run elsewhere only.
const posix = { skip: process.platform === 'win32' };

/** Runs a bin path as if started directly, not by npx (npm test sets npm_command=test). */
function run(script, args, env = {}, nodeArgs = []) {
  const base = { ...process.env };
  delete base.TF_CMD;
  delete base.npm_command;
  return spawnSync(process.execPath, [...nodeArgs, script, ...args], { encoding: 'utf8', env: { ...base, ...env } });
}

test('passes arguments through to install.sh, which names itself tensorfactory', posix, () => {
  const r = run(bin, ['--help']);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /^ {2}tensorfactory status/m);
  assert.doesNotMatch(r.stdout, /npx tensorfactory/);
});

test('--version prints the package version without the installer', () => {
  const r = run(bin, ['--version']);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /^tensorfactory \d+\.\d+\.\d+\n$/);
});

test('--help names the sandbox commands after the installer usage', posix, () => {
  const r = run(bin, ['--help']);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /tensorfactory status[\s\S]*tensorfactory sandbox --help/);
});

test('remove says how to remove the npm command itself', posix, () => {
  const home = tmp();
  const r = run(bin, ['remove', '--yes'], { HOME: home, XDG_CONFIG_HOME: path.join(home, '.config') });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /Nothing of TensorFactory's is on this computer/);
  assert.match(r.stdout, /npm uninstall -g tensorfactory/);
});

test('returns install.sh exit status: 2 for a tool it does not know', posix, () => {
  const r = run(bin, ['no-such-tool']);
  assert.equal(r.status, 2);
  assert.match(r.stderr, /I don't know 'no-such-tool'/);
});

test('as `tf`, everything but sandbox still reaches install.sh, which names itself tf', posix, () => {
  const tf = path.join(tmp(), 'tf');
  fs.symlinkSync(bin, tf);
  const r = run(tf, ['--help']);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /tf status/);
  assert.doesNotMatch(r.stdout, /tensorfactory status/);
});

test('started by npx, hints say npx tensorfactory', posix, () => {
  const r = run(bin, ['--help'], { npm_command: 'exec' });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /npx tensorfactory status[\s\S]*npx tensorfactory sandbox --help/);
  // an npm that sets no npm_command: the bin's path in the npx cache tells
  const dir = path.join(tmp(), '_npx', '0123abcd', 'node_modules', '.bin');
  fs.mkdirSync(dir, { recursive: true });
  fs.symlinkSync(bin, path.join(dir, 'tensorfactory'));
  const cached = run(path.join(dir, 'tensorfactory'), ['--help']);
  assert.match(cached.stdout, /npx tensorfactory status/);
});

test('on Windows, --help prints only the commands that run there', () => {
  const r = run(bin, ['--help'], {}, ['-r', asWindows]);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /tensorfactory sandbox --help/);
  assert.doesNotMatch(r.stdout, /status/);
});

test('on Windows, an installer command exits 1 and points to WSL', () => {
  const r = run(bin, ['status'], {}, ['-r', asWindows]);
  assert.equal(r.status, 1);
  assert.match(r.stderr, /needs a POSIX shell\. On Windows, run it inside WSL\./);
});
