#!/usr/bin/env node
/**
 * npx tensorfactory [tools or command] [options]: runs the TensorFactory installer (install.sh, shipped in this
 * package; from a checkout, the repo's own copy) with sh, passing every argument through. Exits with its status.
 */
'use strict';
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

if (process.platform === 'win32') {
  console.error('tensorfactory: this needs a POSIX shell. On Windows, run it inside WSL.');
  process.exit(1);
}
const shipped = path.join(__dirname, '..', 'install.sh');
const script = fs.existsSync(shipped) ? shipped : path.join(__dirname, '..', '..', '..', 'install.sh');
const run = spawnSync('sh', [script, ...process.argv.slice(2)], {
  stdio: 'inherit',
  env: { ...process.env, TF_CMD: process.env.TF_CMD || 'npx tensorfactory' },
});
if (run.error) {
  console.error(`tensorfactory: couldn't start sh: ${run.error.message}`);
  process.exit(1);
}
process.exit(run.status ?? 1);
