'use strict';
const { test } = require('node:test');
const assert = require('node:assert');
const { spawnSync } = require('node:child_process');
const path = require('node:path');
const fs = require('node:fs');
const os = require('node:os');

const bin = path.join(__dirname, '..', 'bin', 'tensorfactory.js');

test('passes arguments through to install.sh', () => {
  const r = spawnSync(process.execPath, [bin, '--help'], { encoding: 'utf8' });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /npx tensorfactory status/);
});

test('--version prints the package version without the installer', () => {
  const r = spawnSync(process.execPath, [bin, '--version'], { encoding: 'utf8' });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /^tensorfactory \d+\.\d+\.\d+\n$/);
});

test('--help names the sandbox commands after the installer usage', () => {
  const r = spawnSync(process.execPath, [bin, '--help'], { encoding: 'utf8' });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /npx tensorfactory status[\s\S]*npx tensorfactory sandbox --help/);
});

test('returns install.sh exit status', () => {
  const r = spawnSync(process.execPath, [bin, 'no-such-tool'], { encoding: 'utf8' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /I don't know 'no-such-tool'/);
});

test('as `tf`, everything but sandbox still reaches install.sh, which names itself tf', { skip: process.platform === 'win32' }, () => {
  const tf = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'tf-cli-')), 'tf');
  fs.symlinkSync(bin, tf);
  const r = spawnSync(process.execPath, [tf, '--help'], { encoding: 'utf8', env: { ...process.env, TF_CMD: '' } });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /tf status/);
  assert.doesNotMatch(r.stdout, /npx tensorfactory/);
});
