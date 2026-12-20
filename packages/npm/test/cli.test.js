'use strict';
const { test, after } = require('node:test');
const assert = require('node:assert');
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

const bin = path.join(__dirname, '..', 'bin', 'tensorfactory.js');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'tf-cli-'));
after(() => fs.rmSync(root, { recursive: true, force: true }));
const tmp = () => fs.mkdtempSync(path.join(root, 'home-'));
const posix = { skip: process.platform === 'win32' };

/** Runs a bin path as if started directly, not by npx (npm test sets npm_command=test). */
function run(script, args, env = {}) {
  const home = tmp();
  const base = {
    ...process.env,
    HOME: home,
    USERPROFILE: home,
    APPDATA: path.join(home, 'Roaming'),
    LOCALAPPDATA: path.join(home, 'Local'),
    XDG_CONFIG_HOME: path.join(home, '.config'),
    TENSORFACTORY_API_KEY: '',
    TENSORFACTORY_BASE_URL: 'http://127.0.0.1:1/v1'
  };
  delete base.TF_CMD;
  delete base.npm_command;
  return spawnSync(process.execPath, [script, ...args], { encoding: 'utf8', env: { ...base, ...env }, timeout: 15000 });
}

test('--help shows installer usage as tensorfactory, then sandbox commands', () => {
  const r = run(bin, ['--help']);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /^ {2}tensorfactory status[\s\S]*tensorfactory sandbox --help/m);
  assert.doesNotMatch(r.stdout, /npx tensorfactory/);
});

test('--version prints the package version without the installer', () => {
  const r = run(bin, ['--version']);
  assert.equal(r.status, 0);
  assert.match(r.stdout, /^tensorfactory \d+\.\d+\.\d+\n$/);
});

test('remove says how to remove the npm command itself', posix, () => {
  const r = run(bin, ['remove', '--yes']);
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

test('the short entry point names both installer and sandbox commands', () => {
  const r = run(path.join(__dirname, '..', 'bin', 'tf.js'), ['--help']);
  assert.equal(r.status, 0, r.stderr);
  assert.match(r.stdout, /\bstatus\b[\s\S]*tf sandbox --help/);
});

test('Windows passes a single argument with spaces without splitting it into two commands', { skip: process.platform !== 'win32' }, () => {
  const r = run(bin, ['opencode --help']);
  assert.equal(r.status, 2, r.stderr);
  assert.match(r.stderr, /Unknown command/);
});
