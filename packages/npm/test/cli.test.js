'use strict';
const { test } = require('node:test');
const assert = require('node:assert');
const { spawnSync } = require('node:child_process');
const path = require('node:path');

const bin = path.join(__dirname, '..', 'bin', 'tensorfactory.js');

test('passes arguments through to install.sh', () => {
  const r = spawnSync(process.execPath, [bin, '--help'], { encoding: 'utf8' });
  assert.equal(r.status, 0);
  assert.match(r.stdout, /npx tensorfactory status/);
});

test('returns install.sh exit status', () => {
  const r = spawnSync(process.execPath, [bin, 'no-such-tool'], { encoding: 'utf8' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /I don't know 'no-such-tool'/);
});
